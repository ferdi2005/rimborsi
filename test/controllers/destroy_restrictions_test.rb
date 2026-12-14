require "test_helper"

class DestroyRestrictionsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    sign_in @user
  end

  test "prevents deleting a vehicle used by an expense and handles HTML and JSON cleanly" do
    vehicle = vehicles(:one)
    reimboursements(:one).expenses.create!(
      car: true,
      vehicle: vehicle,
      purpose: "Trasferta",
      date: Date.current,
      calculation_date: Date.current,
      departure: "Bari",
      arrival: "Lecce",
      distance: 150,
      return_trip: false,
      quota_capitale: 0.2,
      carburante: 0.1,
      pneumatici: 0.05,
      manutenzione: 0.05
    )

    assert_no_difference("Vehicle.count") do
      delete vehicle_url(vehicle)
    end
    assert_redirected_to vehicles_url
    assert flash[:alert].present?

    assert_no_difference("Vehicle.count") do
      delete vehicle_url(vehicle, format: :json)
    end
    assert_response :unprocessable_entity
  end

  test "deletes an unused vehicle normally" do
    unused = Vehicle.create!(
      user: @user,
      name: "Auto secondaria",
      vehicle_category: :autovettura,
      fuel_type: :benzina_verde,
      brand: "Fiat",
      model: "Panda"
    )

    assert_difference("Vehicle.count", -1) do
      delete vehicle_url(unused)
    end
    assert_redirected_to vehicles_url
    assert flash[:notice].present?
  end

  test "prevents deleting a bank account used by a reimbursement and handles HTML and JSON cleanly" do
    bank_account = bank_accounts(:one)

    assert_no_difference("BankAccount.count") do
      delete bank_account_url(bank_account)
    end
    assert_redirected_to bank_accounts_url
    assert flash[:alert].present?

    assert_no_difference("BankAccount.count") do
      delete bank_account_url(bank_account, format: :json)
    end
    assert_response :unprocessable_entity
  end

  test "deletes an unused bank account normally" do
    unused = BankAccount.create!(
      user: @user,
      iban: "IT60X0542811101000000123456",
      owner: "Mario Rossi",
      bank_name: "Banca Test"
    )

    assert_difference("BankAccount.count", -1) do
      delete bank_account_url(unused)
    end
    assert_redirected_to bank_accounts_url
    assert flash[:notice].present?
  end
end
