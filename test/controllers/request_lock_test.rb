require "test_helper"

# A request locks once a donor has a live (non-rejected) offer on it, so the
# charity can't change what the donor offered against.
class RequestLockTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @charity_user = User.create!(email: "lock-charity@example.com", password: "password", role: :charity)
    @charity = Charity.create!(user: @charity_user, org_name: "Lock Charity", approved: true,
                               address_attributes: { postal_code: "1500001", region: "Kanto", prefecture: "Tokyo",
                                                     city: "Shibuya", street: "1-2-3" })
    @donor_user = User.create!(email: "lock-donor@example.com", password: "password", role: :donor)
    @donor = Donor.create!(user: @donor_user, display_name: "Lock Donor")
    @other_donor_user = User.create!(email: "lock-other@example.com", password: "password", role: :donor)
    Donor.create!(user: @other_donor_user, display_name: "Other Donor")

    @need = Request.create!(charity: @charity, title: "rice", description: "need rice", condition: "new",
                            urgency: "low", category: ["food"], quantity_needed: 5)
  end

  def create_offer(status: "submitted")
    offer = Offer.new(request: @need, donor: @donor, quantity_offered: 1, condition: "new",
                      can_ship_by: Date.tomorrow, status: status)
    offer.photos.attach(io: StringIO.new("fake"), filename: "photo.jpg", content_type: "image/jpeg")
    offer.save!
    offer
  end

  def update_params(attrs)
    { request: { title: "rice", description: "need rice", condition: "new", urgency: "low",
                 category: ["", "food"], quantity_needed: 5 }.merge(attrs) }
  end

  test "charity can edit any field before an offer exists" do
    sign_in @charity_user

    patch request_path(id: @need.id), params: update_params(title: "beans", quantity_needed: 3)

    assert_equal "beans", @need.reload.title
    assert_equal 3, @need.quantity_needed
  end

  test "a locked update ignores changes to locked fields" do
    create_offer
    sign_in @charity_user

    patch request_path(id: @need.id), params: update_params(title: "beans")

    assert_redirected_to request_path(id: @need.id)
    assert_equal "rice", @need.reload.title
  end

  # Disabled checkboxes aren't submitted, so a locked form sends only Rails' hidden "" category field
  test "a locked update doesn't wipe the categories" do
    create_offer
    sign_in @charity_user

    patch request_path(id: @need.id), params: update_params(category: [""])

    # The save must go through: a failed "can't be blank" save would also leave categories unchanged
    assert_redirected_to request_path(id: @need.id)
    assert_equal ["food"], @need.reload.category
  end

  test "a locked update can change the urgency" do
    create_offer
    sign_in @charity_user

    patch request_path(id: @need.id), params: update_params(urgency: "urgent")

    assert_equal "urgent", @need.reload.urgency
  end

  test "a locked update can raise the quantity" do
    create_offer
    sign_in @charity_user

    patch request_path(id: @need.id), params: update_params(quantity_needed: 7)

    assert_equal 7, @need.reload.quantity_needed
  end

  test "a locked update can't lower the quantity" do
    create_offer
    sign_in @charity_user

    patch request_path(id: @need.id), params: update_params(quantity_needed: 2)

    assert_response :unprocessable_entity
    assert_equal 5, @need.reload.quantity_needed
  end

  test "edit page shows the locked notice" do
    create_offer
    sign_in @charity_user

    get edit_request_path(id: @need.id)

    assert_response :success
    assert_match I18n.t("requests.locked_notice"), response.body
  end

  test "request page explains why delete is disabled" do
    create_offer
    sign_in @charity_user

    get request_path(id: @need.id)

    assert_response :success
    assert_match I18n.t("requests.delete_locked"), response.body
  end

  test "charity can't delete a request with a live offer" do
    create_offer
    sign_in @charity_user

    assert_no_difference "Request.count" do
      delete request_path(id: @need.id)
    end
    assert_equal "active", @need.reload.status
  end

  test "deleting a request with only rejected offers archives it instead" do
    offer = create_offer
    offer.update!(status: "rejected", rejection_reason: "no longer needed")
    sign_in @charity_user

    assert_no_difference "Request.count" do
      delete request_path(id: @need.id)
    end
    assert @need.reload.archived?
    assert_equal "no longer needed", offer.reload.rejection_reason
    assert_equal I18n.t("messages.request_deleted"), flash[:notice]
  end

  test "deleting a request with no offers destroys it" do
    sign_in @charity_user

    assert_difference "Request.count", -1 do
      delete request_path(id: @need.id)
    end
    assert_equal I18n.t("messages.request_deleted"), flash[:notice]
  end

  test "an archived request is hidden from the public but open to donors who offered" do
    create_offer(status: "rejected")
    @need.archive!

    sign_in @other_donor_user
    get request_path(id: @need.id)
    assert_response :redirect

    sign_in @donor_user
    get request_path(id: @need.id)
    assert_response :success
  end

  test "charity can reject a submitted offer but not an approved one" do
    submitted = create_offer
    sign_in @charity_user

    assert OfferPolicy.new(@charity_user, submitted).reject?

    submitted.update!(status: "approved")
    assert_not OfferPolicy.new(@charity_user, submitted).reject?

    patch reject_offer_path(id: submitted.id), params: { rejection_reason: "changed my mind" }
    assert_equal "approved", submitted.reload.status
  end

  test "admin can reject an offer at any stage" do
    admin = User.create!(email: "lock-admin@example.com", password: "password", role: :admin)
    offer = create_offer(status: "shipped")

    assert OfferPolicy.new(admin, offer).reject?
  end

  test "donor can't edit an offer once it's sent" do
    offer = create_offer
    sign_in @donor_user

    patch offer_path(id: offer.id), params: { offer: { quantity_offered: 3, message: "changed" } }

    assert_equal 1, offer.reload.quantity_offered
  end

  test "saving delivery details only changes delivery fields" do
    offer = create_offer(status: "approved")
    sign_in @donor_user

    patch mark_as_shipped_offer_path(id: offer.id),
          params: { offer: { tracking_number: "TRACK123", estimated_arrival: Date.tomorrow, quantity_offered: 3 } }

    offer.reload
    assert_equal "shipped", offer.status
    assert_equal "TRACK123", offer.tracking_number
    assert_equal 1, offer.quantity_offered
  end

  test "donor can withdraw an offer only until the charity responds" do
    offer = create_offer
    assert OfferPolicy.new(@donor_user, offer).destroy?

    offer.update!(status: "approved")
    assert_not OfferPolicy.new(@donor_user, offer).destroy?
  end

  test "new offer form warns that the offer locks once sent" do
    sign_in @other_donor_user

    get request_path(id: @need.id)

    assert_response :success
    assert_match ERB::Util.html_escape(I18n.t("offers.locked_once_sent")), response.body
  end
end
