require "test_helper"

class ReimboursementConstraintsTest < ActiveSupport::TestCase
  test "clears role_other when role does not require it" do
    reimb = Reimboursement.create!(
      user: users(:one),
      bank_account: bank_accounts(:one),
      fund: funds(:one),
      project: "Test role_other",
      role: "volunteer",
      role_other: "Valore residuo",
      status: :draft
    )

    assert_nil reimb.role_other
  end

  test "rejects bank_account owned by another user" do
    reimb = Reimboursement.new(
      user: users(:one),
      bank_account: bank_accounts(:two),
      fund: funds(:one),
      project: "IBAN altrui",
      role: "volunteer",
      status: :draft
    )

    assert_not reimb.valid?
    assert reimb.errors[:bank_account].any?
  end

  test "rejects inactive fund on new assignment but preserves existing historical reimbursements" do
    inactive_fund = Fund.create!(name: "Fondo chiuso", budget: 1000, active: false)

    reimb = Reimboursement.new(
      user: users(:one),
      bank_account: bank_accounts(:one),
      fund: inactive_fund,
      project: "Progetto su fondo chiuso",
      role: "volunteer",
      status: :draft
    )
    assert_not reimb.valid?
    assert reimb.errors[:fund].any?

    # Existing reimbursement remains valid if its fund is deactivated later and fund_id is unchanged
    existing = reimboursements(:one)
    existing.fund.update!(active: false)
    existing.project = "Titolo aggiornato"
    assert existing.valid?
  end
end
