require "test_helper"

class ExpenseConstraintsTest < ActiveSupport::TestCase
  setup do
    @reimboursement = reimboursements(:one)
    @draft = Reimboursement.create!(
      user: users(:one),
      bank_account: bank_accounts(:one),
      fund: funds(:one),
      project: "Test vincoli spesa",
      role: "volunteer",
      status: :draft
    )
    @pdf = Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/test.pdf"), "application/pdf")
  end

  test "enforces upper bounds on amounts, distance, and car rates even in draft" do
    exp = @draft.expenses.build(
      car: false,
      purpose: "Importo eccessivo",
      date: Date.current,
      amount: Expense::MAX_AMOUNT + 0.01,
      requested_amount: Expense::MAX_AMOUNT + 0.01
    )
    assert_not exp.valid?
    assert exp.errors[:amount].any?
    assert exp.errors[:requested_amount].any?

    car_exp = @draft.expenses.build(
      car: true,
      vehicle: vehicles(:one),
      purpose: "Distanza e tariffe eccessive",
      date: Date.current,
      calculation_date: Date.current,
      departure: "Bari",
      arrival: "Milano",
      distance: Expense::MAX_DISTANCE_KM + 1,
      return_trip: false,
      quota_capitale: Expense::MAX_CAR_RATE_PER_KM + 0.1,
      carburante: 0.1,
      pneumatici: 0.1,
      manutenzione: 0.1
    )
    assert_not car_exp.valid?
    assert car_exp.errors[:distance].any?
    assert car_exp.errors[:quota_capitale].any?
  end

  test "clears car fields automatically when car is false" do
    expense = @draft.expenses.create!(
      car: false,
      purpose: "Biglietto treno",
      date: Date.current,
      amount: 35.0,
      requested_amount: 35.0,
      vehicle: vehicles(:one),
      departure: "Bari",
      arrival: "Roma",
      distance: 450,
      return_trip: true,
      quota_capitale: 0.2,
      carburante: 0.1,
      pneumatici: 0.05,
      manutenzione: 0.05,
      attachment: @pdf
    )

    Expense::CAR_FIELDS.each do |field|
      assert_nil expense.public_send(field), "Expected #{field} to be cleared when car is false"
    end
  end

  test "requires vehicle to belong to reimbursement user" do
    other_vehicle = vehicles(:two)
    car_exp = @reimboursement.expenses.build(
      car: true,
      vehicle: other_vehicle,
      purpose: "Veicolo altrui",
      date: Date.current,
      calculation_date: Date.current,
      departure: "Bari",
      arrival: "Foggia",
      distance: 100,
      return_trip: false,
      quota_capitale: 0.2,
      carburante: 0.1,
      pneumatici: 0.05,
      manutenzione: 0.05
    )

    assert_not car_exp.valid?
    assert car_exp.errors[:vehicle].any?
  end

  test "checks for duplicate attachments on update when attachment is replaced, but not on metadata updates" do
    shared_content = "%PDF-1.4\nduplicate-content-test\n"

    existing_exp = @draft.expenses.create!(
      car: false,
      purpose: "Spesa originale",
      date: Date.current,
      amount: 20.0,
      requested_amount: 20.0
    )
    existing_exp.attachment.attach(io: StringIO.new(shared_content), filename: "orig.pdf", content_type: "application/pdf")
    existing_exp.save!

    second_exp = @draft.expenses.create!(
      car: false,
      purpose: "Seconda spesa",
      date: Date.current,
      amount: 25.0,
      requested_amount: 25.0
    )
    second_exp.attachment.attach(io: StringIO.new("%PDF-1.4\nunique\n"), filename: "unique.pdf", content_type: "application/pdf")
    second_exp.save!

    assert_equal 0, @draft.notes.count

    # Updating only purpose does not trigger duplicate check
    second_exp.update!(purpose: "Seconda spesa modificata")
    assert_equal 0, @draft.notes.count

    # Replacing attachment with duplicate content creates duplicate warning note
    second_exp.attachment.attach(io: StringIO.new(shared_content), filename: "dup.pdf", content_type: "application/pdf")
    second_exp.save!
    assert_equal 1, @draft.notes.count
    assert_match(/file duplicati/, @draft.notes.last.text)
  end
end
