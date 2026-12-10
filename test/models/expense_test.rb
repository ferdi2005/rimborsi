require "test_helper"
require "minitest/mock"

class ExpenseTest < ActiveSupport::TestCase
  def setup
    @user = users(:one)
    @fund = funds(:one)
    @reimboursement = reimboursements(:one)
  end

  test "should detect electronic invoice XML file" do
    expense = Expense.new(
      purpose: "Test expense",
      amount: 100.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement,
    )

    # Simula un file XML
    xml_content = create_sample_electronic_invoice_xml
    file = Tempfile.new([ "test_invoice", ".xml" ])
    file.write(xml_content)
    file.rewind

    expense.attachment.attach(
      io: file,
      filename: "fattura_elettronica.xml",
      content_type: "application/xml"
    )

    assert expense.electronic_invoice?, "Should detect XML electronic invoice"

    file.close
    file.unlink
  end

  test "should detect electronic invoice P7M file" do
    expense = Expense.new(
      purpose: "Test expense",
      amount: 100.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement,
    )

    # Simula un file P7M
    xml_content = create_sample_electronic_invoice_xml
    file = Tempfile.new([ "test_invoice", ".xml.p7m" ])
    file.write(xml_content)
    file.rewind

    expense.attachment.attach(
      io: file,
      filename: "fattura_elettronica.xml.p7m",
      content_type: "application/pkcs7-mime"
    )

    assert expense.electronic_invoice?, "Should detect P7M electronic invoice"

    file.close
    file.unlink
  end

  test "should not detect non-electronic invoice files" do
    expense = Expense.new(
      purpose: "Test expense",
      amount: 100.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement,
    )

    # Simula un file PDF normale
    file = Tempfile.new([ "test_document", ".pdf" ])
    file.write("Some PDF content")
    file.rewind

    expense.attachment.attach(
      io: file,
      filename: "document.pdf",
      content_type: "application/pdf"
    )

    assert_not expense.electronic_invoice?, "Should not detect PDF as electronic invoice"

    file.close
    file.unlink
  end

  private

  def create_sample_electronic_invoice_xml
    <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <p:FatturaElettronica>
        <FatturaElettronicaHeader>
          <DatiTrasmissione>
            <IdTrasmittente>
              <IdPaese>IT</IdPaese>
              <IdCodice>12345678901</IdCodice>
            </IdTrasmittente>
          </DatiTrasmissione>
          <CedentePrestatore>
            <DatiAnagrafici>
              <IdFiscaleIVA>
                <IdPaese>IT</IdPaese>
                <IdCodice>12345678901</IdCodice>
              </IdFiscaleIVA>
              <Denominazione>Fornitore Test S.r.l.</Denominazione>
            </DatiAnagrafici>
            <Sede>
              <Indirizzo>Via Test 123</Indirizzo>
              <CAP>00100</CAP>
              <Comune>Roma</Comune>
              <Provincia>RM</Provincia>
              <Nazione>IT</Nazione>
            </Sede>
          </CedentePrestatore>
          <CessionarioCommittente>
            <DatiAnagrafici>
              <IdFiscaleIVA>
                <IdPaese>IT</IdPaese>
                <IdCodice>98765432109</IdCodice>
              </IdFiscaleIVA>
              <Denominazione>Cliente Test S.r.l.</Denominazione>
            </DatiAnagrafici>
            <Sede>
              <Indirizzo>Via Cliente 456</Indirizzo>
              <CAP>00200</CAP>
              <Comune>Milano</Comune>
              <Provincia>MI</Provincia>
              <Nazione>IT</Nazione>
            </Sede>
          </CessionarioCommittente>
        </FatturaElettronicaHeader>
        <FatturaElettronicaBody>
          <DatiGenerali>
            <DatiGeneraliDocumento>
              <TipoDocumento>TD01</TipoDocumento>
              <Divisa>EUR</Divisa>
              <Data>2025-01-01</Data>
              <Numero>001</Numero>
              <ImportoTotaleDocumento>122.00</ImportoTotaleDocumento>
            </DatiGeneraliDocumento>
          </DatiGenerali>
          <DatiBeniServizi>
            <DettaglioLinee>
              <NumeroLinea>1</NumeroLinea>
              <Descrizione>Servizio di consulenza</Descrizione>
              <Quantita>1.00</Quantita>
              <PrezzoUnitario>100.00</PrezzoUnitario>
              <PrezzoTotale>100.00</PrezzoTotale>
              <AliquotaIVA>22.00</AliquotaIVA>
            </DettaglioLinee>
            <DatiRiepilogo>
              <AliquotaIVA>22.00</AliquotaIVA>
              <ImponibileImporto>100.00</ImponibileImporto>
              <Imposta>22.00</Imposta>
            </DatiRiepilogo>
          </DatiBeniServizi>
        </FatturaElettronicaBody>
      </p:FatturaElettronica>
    XML
  end

  test "should process electronic invoice correctly" do
    expense = Expense.new(
      purpose: "Test expense with electronic invoice",
      amount: 100.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement,
    )

    # Crea un file XML con dati del fornitore
    xml_content = create_sample_electronic_invoice_xml
    file = Tempfile.new([ "test_invoice", ".xml" ])
    file.write(xml_content)
    file.rewind

    # Allega il file e salva l'expense
    expense.attachment.attach(
      io: file,
      filename: "fattura_elettronica.xml",
      content_type: "application/xml"
    )

    expense.save!

    assert expense.electronic_invoice?, "Should recognize XML electronic invoice"
    assert expense.has_invoice_pdf?, "Should generate invoice PDF"
    assert expense.pdf_attachment.attached?
    assert_equal "fattura_elettronica_fattura.pdf", expense.pdf_attachment.filename.to_s
    assert expense.pdf_attachment.byte_size > 0

    file.close
    file.unlink
  end

  test "should process real signed invoice file IT03237470236_g1vSP.xml" do
    expense = Expense.new(
      purpose: "Real electronic invoice",
      amount: 40.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement
    )

    file = File.open(Rails.root.join("IT03237470236_g1vSP.xml"))
    expense.attachment.attach(
      io: file,
      filename: "IT03237470236_g1vSP.xml",
      content_type: "application/xml"
    )

    expense.save!
    file.close

    assert expense.electronic_invoice?, "Should recognize real invoice as electronic invoice"
    assert expense.has_invoice_pdf?, "Should generate PDF for real invoice"
    assert expense.pdf_attachment.attached?
    assert_equal "IT03237470236_g1vSP_fattura.pdf", expense.pdf_attachment.filename.to_s
    assert expense.pdf_attachment.byte_size > 0
  end

  test "should still recognize invoice when PDF generation fails" do
    expense = Expense.new(
      purpose: "Test expense with failed PDF generation",
      amount: 100.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement
    )

    xml_content = create_sample_electronic_invoice_xml
    file = Tempfile.new([ "test_invoice", ".xml" ])
    file.write(xml_content)
    file.rewind

    expense.attachment.attach(
      io: file,
      filename: "fattura_senza_pdf.xml",
      content_type: "application/xml"
    )

    # Simula un fallimento nella conversione del PDF
    ElectronicInvoiceHelper.stub :convert_to_pdf, ->(*) { raise StandardError, "Errore simulato conversione PDF" } do
      assert_nothing_raised do
        expense.save!
      end

      assert expense.electronic_invoice?, "La fattura deve essere comunque riconosciuta come fattura elettronica"
      assert_not expense.has_invoice_pdf?, "Il PDF non deve essere presente se la conversione è fallita"

      # Verifica helper di presentazione
      helper = Object.new.extend(ExpensesHelper)
      assert_equal "Fattura elettronica", helper.file_type_text(expense)
      assert_equal "fas fa-file-invoice", helper.file_icon(expense)
      assert_equal "bg-warning", helper.file_badge_class(expense)
    end

    file.close
    file.unlink
  end

  test "bank receipt attachment is optional for non-employee roles" do
    expense = Expense.new(
      purpose: "Volunteer expense",
      amount: 50.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement
    )

    file = Tempfile.new([ "test_receipt", ".pdf" ])
    file.write("%PDF-1.4 test")
    file.rewind

    expense.attachment.attach(
      io: file,
      filename: "receipt.pdf",
      content_type: "application/pdf"
    )

    assert expense.valid?, "Expense should be valid without bank receipt for volunteer role"

    file.close
    file.unlink
  end

  test "bank receipt attachment is mandatory for employee_collaborator role" do
    @reimboursement.update_column(:role, "employee_collaborator")

    expense = Expense.new(
      purpose: "Employee expense",
      amount: 50.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement
    )

    file = Tempfile.new([ "test_receipt", ".pdf" ])
    file.write("%PDF-1.4 test")
    file.rewind

    expense.attachment.attach(
      io: file,
      filename: "receipt.pdf",
      content_type: "application/pdf"
    )

    assert_not expense.valid?, "Expense should be invalid without bank receipt for employee_collaborator"
    assert expense.errors[:bank_receipt_attachment].present?
    assert_includes expense.errors[:bank_receipt_attachment].first, "TUIR"

    bank_receipt_file = Tempfile.new([ "bank_receipt", ".pdf" ])
    bank_receipt_file.write("%PDF-1.4 bank receipt")
    bank_receipt_file.rewind

    expense.bank_receipt_attachment.attach(
      io: bank_receipt_file,
      filename: "bank_receipt.pdf",
      content_type: "application/pdf"
    )

    assert expense.valid?, "Expense should be valid when bank receipt is attached"

    file.close
    file.unlink
    bank_receipt_file.close
    bank_receipt_file.unlink
  end

  test "historical persisted expenses already submitted without bank receipt remain valid" do
    @reimboursement.update_column(:role, "employee_collaborator")
    @reimboursement.update_column(:status, 0) # created

    expense = Expense.new(
      purpose: "Old Employee expense",
      amount: 50.0,
      date: Date.current,
      fund: @fund,
      reimboursement: @reimboursement
    )

    file = Tempfile.new([ "test_receipt", ".pdf" ])
    file.write("%PDF-1.4 test")
    file.rewind

    expense.attachment.attach(
      io: file,
      filename: "receipt.pdf",
      content_type: "application/pdf"
    )

    # Salviamo saltando la validazione (simulando una spesa creata prima dell'introduzione della regola)
    expense.save!(validate: false)

    # Quando l'oggetto persisted viene ricaricato e validato, non deve fallire
    assert expense.valid?, "Historical persisted expense should remain valid"

    file.close
    file.unlink
  end
end
