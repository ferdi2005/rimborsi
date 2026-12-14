class ExpensesController < ApplicationController
  before_action :set_expense, only: %i[ download_invoice_pdf ]

  # GET /expenses/1/download_invoice_pdf
  def download_invoice_pdf
    if @expense.pdf_attachment.attached?
      send_data @expense.pdf_attachment.download,
                filename: @expense.pdf_attachment.filename.to_s,
                type: "application/pdf",
                disposition: "attachment"
    else
      redirect_back(fallback_location: reimboursement_path(@expense.reimboursement), alert: t("controllers.expenses.invoice_pdf_not_available"))
    end
  end

  private

  def set_expense
    @expense =
      if current_user.admin?
        Expense.find(params[:id])
      else
        current_user.expenses.find(params[:id])
      end
  end
end
