require "test_helper"

class ExpensesControllerTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    @user = users(:one)
    @other_user = users(:two)
    @expense = expenses(:one)
    @expense.pdf_attachment.attach(
      io: StringIO.new("%PDF-1.4\ninvoice\n"),
      filename: "fattura.pdf",
      content_type: "application/pdf"
    )
  end

  test "downloads invoice pdf for owner and blocks other non-admin users" do
    sign_in @user
    get download_invoice_pdf_expense_url(@expense)
    assert_response :success
    assert_equal "application/pdf", response.media_type

    other_expense = expenses(:two)
    sign_in @user
    get download_invoice_pdf_expense_url(other_expense)
    assert_response :not_found
  end

  test "does not expose scaffold create, update, or destroy routes for expenses" do
    sign_in @user

    post "/expenses", params: { expense: { amount: 10 } }
    assert_response :not_found

    patch "/expenses/#{@expense.id}", params: { expense: { amount: 10 } }
    assert_response :not_found

    delete "/expenses/#{@expense.id}"
    assert_response :not_found
  end
end
