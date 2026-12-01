class RequestsController < ApplicationController
  before_action :set_request, only: %i[show edit update archive destroy]
  before_action :show_back_button, only: %i[index show new create edit update]

  def index
    # Start with your policy scope and include charity to avoid N+1 queries
    @requests = policy_scope(Request).includes(charity: :address).where.not(status: %w[inactive archived])
    @requests = @requests.where("quantity_remaining > 0")

    # Setup dynamic variables for your dropdown menus
    @categories = CategoryList::CATEGORIES.keys

    # 1. Text Search (Title only: matching charity names would reveal who posted a request)
    if params[:query].present?
      # ILIKE is PostgreSQL's case-insensitive search
      @requests = @requests.where("requests.title ILIKE :query", query: "%#{params[:query]}%")
    end

    # 2. Category Filter
    if params[:category].present?
      categories = Array(params[:category]).reject(&:blank?)
      @requests = @requests.where("category && ARRAY[?]::varchar[]", categories) if categories.any?
    end

    # 3. Prefecture Filter
    if params[:prefecture].present?
      # The charity's prefecture lives on its address
      @requests = @requests.joins(charity: :address).where(addresses: { prefecture: params[:prefecture] })
    end

    # 4. "No Offers Yet" Checkbox
    if params[:no_offers] == "1"
      # left_outer_joins grabs all requests, even if they have no offers.
      # where(offers: { id: nil }) filters it down to ONLY the ones with no matches.
      @requests = @requests.left_outer_joins(:offers).where(offers: { id: nil })
    end

    # 5. Shipping is a charity-wide setting
    @requests = @requests.joins(:charity).where(charities: { accepts_shipping: true }) if params[:shipping] == "1"

    # 6. Drop-off: the need allows it and its charity takes drop-offs
    if params[:drop_off] == "1"
      @requests = @requests.joins(:charity).where(allows_drop_off: true, charities: { accepts_drop_off: true })
    end

    @requests = @requests.order(created_at: :desc)
  end

  def show
    authorize @request
    @offers = @request.offers.includes(:feedback)
    set_donor

    # Pre-select the first way this need can be reached (drop-off if the charity doesn't ship)
    @offer = Offer.new(request: @request, donor: @donor, delivery_method: @request.delivery_methods.first || "shipping")
    @first_offer = @donor.nil? || @donor.offers.none?
    @my_offer = (@offers.find_by(donor: @donor) if @donor)
    @editing_offer = @offers.find_by(id: params[:edit_offer])

    # KT TO DO: Add "similar requests logic (2 random requests with same name / category)"
  end

  def new
    # New needs follow the charity's drop-off setting; the charity can untick it per need
    @request = Request.new(
      quantity_needed: 1,
      urgency: "medium",
      allows_drop_off: current_charity&.accepts_drop_off? || false
    )
    authorize @request
  end

  def create
    if current_user.charity.nil?
      redirect_to root_path
      return
    end
    @request = Request.new(request_params)
    @request.charity = current_user.charity
    @request.save ? redirect_to(request_path(@request)) : render(:new, status: :unprocessable_entity)
    authorize @request
  end

  def edit
    authorize @request
  end

  def update
    authorize @request

    old_needed = @request.quantity_needed
    old_remaining = @request.quantity_remaining

    if @request.update(permitted_update_params)
      difference = @request.quantity_needed - old_needed
      new_remaining = [old_remaining + difference, 0].max
      @request.update_column(:quantity_remaining, new_remaining)
      redirect_to request_path
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # def activate
  # end

  # def deactivate
  #   authorize @request
  # end

  def archive
    authorize @request
    @request.archive!
    redirect_to request_path(@request), notice: t("messages.request_archived")
  end

  def destroy
    authorize @request
    # Rejected offers stay behind so the donor's rejection notification (and its
    # reason) still has a need to link to. Archive instead of deleting them.
    # To the charity it's a delete either way, so both paths show the same message.
    if @request.offers.exists?
      @request.archive!
    else
      @request.destroy
    end
    redirect_to charities_dashboard_path, notice: t("messages.request_deleted")
  end

  private

  def set_request
    @request = Request.find(params[:id])
  end

  def set_donor
    @donor = current_user&.donor
  end

  # A locked request (live offer) only accepts urgency and quantity changes. Slicing here
  # also drops the hidden "" category checkbox field, which would otherwise clear categories.
  def permitted_update_params
    @request.locked? ? request_params.slice(*Request::LOCKED_EDITABLE_PARAMS) : request_params
  end

  def request_params
    params.require(:request).permit(:title, :description, :quantity_needed,
                                    :quantity_remaining, :condition, :urgency,
                                    :status, :estimated_arrival, :allows_drop_off,
                                    category: [], subcategory: [])
  end
end
