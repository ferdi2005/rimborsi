require "test_helper"

class ExpensesHelperTest < ActionView::TestCase
  include ExpensesHelper

  setup do
    @expense = Expense.new(
      purpose: "Test invoice",
      amount: 40.0,
      fund: funds(:one),
      reimboursement: reimboursements(:one),
      date: Date.current
    )
  end

  test "electronic invoice without PDF is still recognized as invoice" do
    file = Tempfile.new([ "test_invoice", ".xml" ])
    file.write("<p:FatturaElettronica><test/></p:FatturaElettronica>")
    file.rewind

    @expense.attachment.attach(
      io: file,
      filename: "IT03237470236_g1vSP.xml",
      content_type: "application/xml"
    )

    assert @expense.electronic_invoice?
    assert_not @expense.has_invoice_pdf?

    assert_equal "Fattura elettronica", file_type_text(@expense)
    assert_equal "fas fa-file-invoice", file_icon(@expense)
    assert_equal "bg-warning", file_badge_class(@expense)

    file.close
    file.unlink
  end

  test "electronic invoice with PDF has success badge class" do
    file = Tempfile.new([ "test_invoice", ".xml" ])
    file.write("<p:FatturaElettronica><test/></p:FatturaElettronica>")
    file.rewind

    @expense.attachment.attach(
      io: file,
      filename: "IT03237470236_g1vSP.xml",
      content_type: "application/xml"
    )

    pdf_file = Tempfile.new([ "test_pdf", ".pdf" ])
    pdf_file.write("%PDF-1.4 test")
    pdf_file.rewind

    @expense.pdf_attachment.attach(
      io: pdf_file,
      filename: "IT03237470236_g1vSP_fattura.pdf",
      content_type: "application/pdf"
    )

    assert @expense.electronic_invoice?
    assert @expense.has_invoice_pdf?

    assert_equal "Fattura elettronica", file_type_text(@expense)
    assert_equal "fas fa-file-invoice", file_icon(@expense)
    assert_equal "bg-success", file_badge_class(@expense)

    file.close
    file.unlink
    pdf_file.close
    pdf_file.unlink
  end
end
