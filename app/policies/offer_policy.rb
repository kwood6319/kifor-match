class OfferPolicy < ApplicationPolicy
  # NOTE: Up to Pundit v2.3.1, the inheritance was declared as
  # `Scope < Scope` rather than `Scope < ApplicationPolicy::Scope`.
  # In most cases the behavior will be identical, but if updating existing
  # code, beware of possible changes to the ancestors:
  # https://gist.github.com/Burgestrand/4b4bc22f31c8a95c425fc0e30d7ef1f5

  class Scope < ApplicationPolicy::Scope
    # NOTE: Be explicit about which records you allow access to!
    def resolve
      return scope.none unless user

      if user.respond_to?(:role) && user.role == "admin"
        scope.all
      elsif user.donor
        scope.where(donor_id: user.donor.id)
      elsif user.charity
        scope.joins(:request).where(requests: { charity_id: user.charity.id })
      else
        scope.none
      end
    end
  end

  def show?
    admin? || owning_donor? || owning_charity?
  end

  def create?
    admin? || (donor.present? && record.request.charity.visible? && !record.request.archived?)
  end

  # Donors can withdraw an offer until the charity responds to it.
  def destroy?
    admin? || (owning_donor? && record.status == "submitted")
  end

  # An offer locks once sent, so the charity never sees it change under them.
  # Donors still add delivery details through mark_as_shipped.
  def edit?
    admin?
  end

  def update?
    admin?
  end

  def archive?
    owning_donor? && record.rejected? && !record.archived?
  end

  def approve?
    admin? || owning_charity?
  end

  # A charity can only reject an offer it hasn't responded to yet (status "submitted").
  # Once it approves the offer (the "Accept" button), the donor is shown the delivery
  # details and may already be packing or shipping, so only admins can reject after that.
  def reject?
    admin? || (owning_charity? && record.status == "submitted")
  end

  def mark_received?
    admin? || owning_charity?
  end

  def resolve?
    admin? && record.status == "flagged"
  end

  def can_edit_shipping?
    admin? || (owning_donor? && record.status.in?(%w[approved shipped]))
  end

  private

  def admin?
    user.respond_to?(:role) && user.role == "admin"
  end

  def donor
    @donor ||= user&.donor
  end

  def charity
    @charity ||= user&.charity
  end

  def owning_donor?
    donor.present? && record.donor_id == donor.id
  end

  def owning_charity?
    charity.present? && record.request.charity_id == charity.id
  end
end
