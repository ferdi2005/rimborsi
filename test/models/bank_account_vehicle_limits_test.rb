require "test_helper"

class BankAccountVehicleLimitsTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(
      email: "model-limits-#{SecureRandom.hex(4)}@example.com",
      password: "Password123!",
      name: "Mario",
      surname: "Rossi",
      fiscal_code: "VRDFNC91B02H501M",
      active: true,
      confirmed_at: Time.current
    )
  end

  test "limits bank accounts to MAX_PER_USER per user on create while allowing updates" do
    BankAccount::MAX_PER_USER.times do |i|
      account = @user.bank_accounts.create!(
        iban: "IT60X0542811101000000123456",
        owner: "Mario Rossi #{i}",
        bank_name: "Banca Etica"
      )
      assert account.persisted?
    end

    extra = @user.bank_accounts.build(
      iban: "IT60X0542811101000000123456",
      owner: "Mario Rossi Extra",
      bank_name: "Banca Etica"
    )
    assert_not extra.valid?
    assert extra.errors[:base].any?

    existing = @user.bank_accounts.first
    assert existing.update(bank_name: "Banca Popolare Etica")
  end

  test "limits vehicles to MAX_PER_USER per user on create while allowing updates" do
    Vehicle::MAX_PER_USER.times do |i|
      vehicle = @user.vehicles.create!(
        name: "Auto #{i}",
        vehicle_category: :autovettura,
        fuel_type: :benzina_verde,
        brand: "Fiat",
        model: "Panda"
      )
      assert vehicle.persisted?
    end

    extra = @user.vehicles.build(
      name: "Auto Extra",
      vehicle_category: :autovettura,
      fuel_type: :benzina_verde,
      brand: "Fiat",
      model: "500"
    )
    assert_not extra.valid?
    assert extra.errors[:base].any?

    existing = @user.vehicles.first
    assert existing.update(model: "Tipo")
  end
end
