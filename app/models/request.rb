class Request < ApplicationRecord
  belongs_to :charity
  has_many :offers, dependent: :destroy
  include CategoryList

  STATUSES = %w[
    active
    fulfilled
    flagged
    archived
  ]

  CONDITIONS = [
    "new",
    "used_like_new",
    "used_very_good",
    "used_good"
  ].freeze

  # CATEGORIES = %w[
  #   food
  #   stationery
  #   hygiene
  #   clothes
  #   baby
  #   cooking
  #   cleaning
  #   seasonal
  #   other
  #   electronics
  #   necessities
  # ]

  # UNITS = %w[
  #   item
  #   box
  #   pack
  #   kg
  #   liter
  #   pair
  #   set
  # ]

  URGENCIES = %w[
    low
    medium
    high
    urgent
  ]

  OPEN_OFFER_STATUSES = %w[submitted approved shipped]

  FULFILLING_STATUSES = %w[received flagged completed].freeze

  # Once a donor has a live offer, these can't change: the donor offered against them.
  # Urgency and raising quantity_needed stay editable since they can't invalidate an offer.
  LOCKED_FIELDS = %w[title description condition category subcategory allows_drop_off].freeze
  LOCKED_EDITABLE_PARAMS = %i[urgency quantity_needed].freeze

  REGIONS_AND_PREFECTURES = {
    "Hokkaido" => %w[Hokkaido],
    "Tohoku" => %w[Aomori Iwate Miyagi Akita Yamagata Fukushima],
    "Kanto" => %w[Ibaraki Tochigi Gunma Saitama Chiba Tokyo Kanagawa],
    "Chubu" => %w[Niigata Toyama Ishikawa Fukui Yamanashi Nagano Gifu Shizuoka Aichi],
    "Kansai" => %w[Mie Shiga Kyoto Osaka Hyogo Nara Wakayama],
    "Chugoku" => %w[Tottori Shimane Okayama Hiroshima Yamaguchi],
    "Shikoku" => %w[Tokushima Kagawa Ehime Kochi],
    "Kyushu" => %w[Fukuoka Saga Nagasaki Kumamoto Oita Miyazaki Kagoshima],
    "Okinawa" => %w[Okinawa]
  }.freeze # Freeze makes this object immutable

  REGIONS = REGIONS_AND_PREFECTURES.keys
  PREFECTURES = REGIONS_AND_PREFECTURES.values.flatten

  # collection_check_boxes submits a hidden "" so an empty selection still posts
  normalizes :category, :subcategory, with: ->(values) { values.compact_blank }

  after_initialize :set_default_status, if: :new_record?
  # Setting qty remaining = qty needed for now
  before_validation :sync_quantity_remaining

  # KT TO DO: Add a character limit to title (length validation + maxlength on the request form)
  validates :title, :description, :condition, :urgency, presence: true
  validates :category, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :quantity_needed, numericality: { greater_than_or_equal_to: 0 }
  validates :quantity_remaining, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  validate :categories_are_valid
  # Only when it's set: archiving an old need mustn't fail because settings changed since
  validate :reachable_by_donors, if: -> { new_record? || will_save_change_to_allows_drop_off? }
  validate :subcategories_are_valid
  validate :locked_fields_unchanged, on: :update

  def set_default_status
    self.status ||= "active"
  end

  def acceptable_conditions
    index = CONDITIONS.index(condition)
    CONDITIONS[0..index]
  end

  def sync_quantity_remaining
    return if quantity_needed.nil?

    fulfilled = offers.where(status: FULFILLING_STATUSES).sum(:quantity_offered)
    self.quantity_remaining = [quantity_needed - fulfilled, 0].max
  end

  def fully_fulfilled?
    quantity_remaining.to_i <= 0
  end

  def quantity_fulfilled
    quantity_needed - quantity_remaining
  end

  def fulfillment_percent
    return 100 if quantity_remaining.to_i.zero?

    (quantity_fulfilled.to_f / quantity_needed * 100).round
  end

  def archived?
    status == "archived"
  end

  # Locked while any offer is still live (anything but rejected). Rejecting or
  # deleting the last live offer unlocks it again.
  def locked?
    offers.where.not(status: "rejected").exists?
  end

  # Donations that have arrived but the charity hasn't given feedback on yet
  def awaiting_feedback?
    offers.where(status: "received").exists?
  end

  # Donations still on their way; archiving declines them and notifies the donors
  def open_offers?
    offers.where(status: OPEN_OFFER_STATUSES).exists?
  end

  # Drop-off needs both: the charity takes drop-offs at all, and allows it for this need
  def drop_off_available?
    allows_drop_off? && charity.accepts_drop_off?
  end

  # How donors can get items to this need, e.g. ["shipping", "drop_off"]
  def delivery_methods
    methods = []
    methods << "shipping" if charity&.accepts_shipping?
    methods << "drop_off" if charity && drop_off_available?
    methods
  end

  def archive!
    transaction do
      update!(status: "archived")
      reject_open_offers!
    end
  end

  private

  def reject_open_offers!
    offers.where(status: OPEN_OFFER_STATUSES).find_each do |offer|
      offer.status = "rejected"
      offer.rejection_reason = I18n.t("messages.request_fulfilled_rejection")
      # Skip validation: unrelated fields (e.g. photos) on an older offer
      # shouldn't block a system-driven status change or roll back the archive.
      offer.save!(validate: false)
    end
  end

  # A charity that doesn't ship must allow drop-off, or donors have no way to give
  def reachable_by_donors
    return if charity.blank? || delivery_methods.any?

    errors.add(:allows_drop_off, :needed_without_shipping)
  end

  def locked_fields_unchanged
    return unless locked?

    (changed & LOCKED_FIELDS).each { |field| errors.add(field, :locked) }

    return unless quantity_needed_changed? && quantity_needed_was && quantity_needed.to_i < quantity_needed_was

    errors.add(:quantity_needed, :cannot_decrease_while_locked)
  end

  def categories_are_valid
    invalid = category - CategoryList::CATEGORIES.keys
    errors.add(:category, "contains invalid values: #{invalid.join(', ')}") if invalid.any?
  end

  def subcategories_are_valid
    return if subcategory.blank?

    allowed = category.flat_map { |cat| CategoryList.subcategories_for(cat) }
    invalid = subcategory - allowed
    errors.add(:subcategory, "contains invalid values: #{invalid.join(', ')}") if invalid.any?
  end
end
