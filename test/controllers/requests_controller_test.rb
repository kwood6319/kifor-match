require "test_helper"

class RequestsControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  # SETUP
  setup do
    @owner_user = User.create!(email: "request_owner@example.com", password: "password123", role: :charity)
    @other_user = User.create!(email: "request_other@example.com", password: "password123", role: :charity)

    @owner_charity = Charity.create!(user: @owner_user, org_name: "Owner Charity", address_attributes: { postal_code: "1500001", region: "Kanto",
                      prefecture: "Tokyo", city: "Shibuya", street: "1-1" }, approved: true,)
    @other_charity = Charity.create!(user: @other_user, org_name: "Other Charity", address_attributes: { postal_code: "1500001", region: "Kanto",
                      prefecture: "Tokyo", city: "Shibuya", street: "1-1" }, approved: true,)

    @owned_request = Request.create!(
    charity: @owner_charity, title: "School supplies", description: "Needed supplies",
    condition: "new", urgency: "medium", quantity_needed: 3, category: ["kids"],
    )
  end


  # TEST REQUEST SECURITY
  test "another charity cannot update the request" do
    sign_in @other_user
    patch request_path(id: @owned_request.id, locale: :en), params: { request: { title: "Chnaged by another charity" } }
    assert_redirected_to root_path
    assert_equal "School supplies", @owned_request.reload.title
  end

  test "another charity cannot delete the request" do
    sign_in @other_user
    delete request_path(id: @owned_request.id, locale: :en)
    assert_redirected_to root_path
    assert Request.exists?(@owned_request.id)
  end

  test "charity cannot set remaining quantity directly" do
    sign_in @owner_user
    patch request_path(id: @owned_request.id, locale: :en), params: { request: { quantity_remaining: 0 } }
    assert_equal 3, @owned_request.reload.quantity_remaining
  end

  # ARCHIVING
  test "another charity cannot archive the request" do
    @owned_request.update_column(:quantity_remaining, 0)
    sign_in @other_user
    patch archive_request_path(id: @owned_request.id, locale: :en)
    assert_redirected_to root_path
    assert_equal "active", @owned_request.reload.status
  end

  test "owner cannot archive an unfulfilled request through update" do
    sign_in @owner_user
    patch request_path(id: @owned_request.id, locale: :en), params: { request: { status: "archived" } }
    assert_equal "active", @owned_request.reload.status
  end

  test "marking a met need as done archives it and returns the charity to its dashboard" do
    create_offer(status: "completed", quantity: 3)
    sign_in @owner_user

    patch archive_request_path(id: @owned_request.id, locale: :en)

    assert_redirected_to charities_dashboard_path(locale: :en)
    assert_response :see_other
    assert @owned_request.reload.archived?
  end

  # DONE BUTTON (a met need has nothing left to do but archive)
  test "a met need with nothing left to do shows only a Done button that archives straight away" do
    create_offer(status: "completed", quantity: 3)
    sign_in @owner_user

    get request_path(id: @owned_request.id, locale: :en)

    assert_select "form[action=?] button", archive_request_path(id: @owned_request.id, locale: :en), text: "Done"
    assert_select "[data-action-url=?]", archive_request_path(id: @owned_request.id, locale: :en), count: 0
    assert_select "a[href=?]", edit_request_path(id: @owned_request.id, locale: :en), count: 0
    assert_select "button", text: "Delete", count: 0
  end

  test "Done asks for confirmation while a donation is waiting for feedback" do
    create_offer(status: "received", quantity: 3)
    sign_in @owner_user

    get request_path(id: @owned_request.id, locale: :en)

    assert_select "button[data-action-url=?]", archive_request_path(id: @owned_request.id, locale: :en) do |buttons|
      assert_equal "Done", buttons.first.text.strip
      assert_equal I18n.t("modals.done_request.awaiting_feedback", locale: :en), buttons.first["data-action-body"]
    end
    assert_select "form[action=?]", archive_request_path(id: @owned_request.id, locale: :en), count: 0
  end

  test "Done asks for confirmation when it would decline donations still on their way" do
    create_offer(status: "submitted", quantity: 1)
    create_offer(status: "completed", quantity: 3)
    sign_in @owner_user

    get request_path(id: @owned_request.id, locale: :en)

    assert_select "button[data-action-body=?]", I18n.t("modals.done_request.open_offers", locale: :en), text: "Done"
  end

  test "a need that isn't met yet keeps Edit and no Done button" do
    sign_in @owner_user

    get request_path(id: @owned_request.id, locale: :en)

    assert_select "a[href=?]", edit_request_path(id: @owned_request.id, locale: :en)
    assert_select "form[action=?]", archive_request_path(id: @owned_request.id, locale: :en), count: 0
    assert_select "button", text: "Done", count: 0
  end

  private

  # Each offer gets its own donor (one offer per donor per need). It's created as
  # submitted (so it passes the remaining-quantity check), then moved to the
  # wanted status, and the request's remaining quantity is re-synced.
  def create_offer(status:, quantity:)
    @donor_count = (@donor_count || 0) + 1
    donor = Donor.create!(display_name: "Request Donor #{@donor_count}",
                          user: User.create!(email: "request_donor#{@donor_count}@example.com",
                                             password: "password123", role: :donor))
    offer = Offer.new(request: @owned_request, donor: donor, quantity_offered: quantity, condition: "new",
                      can_ship_by: Date.tomorrow, status: "submitted")
    offer.photos.attach(io: StringIO.new("fake"), filename: "photo.jpg", content_type: "image/jpeg")
    offer.save!
    offer.update_column(:status, status)
    @owned_request.reload.save!
    offer
  end
end
