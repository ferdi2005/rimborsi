module ElectronicInvoiceHelper
  # Converte una fattura elettronica XML in PDF
  def self.convert_to_pdf(file_content, content_type = nil)
    # Se è un file P7M, decrittalo prima
    xml_content = if is_p7m_file?(content_type)
      decrypt_p7m(file_content)
    else
      file_content
    end

    # Parse dell'XML
    parsed_invoice = parse_xml(xml_content)

    # Genera il PDF
    pdf_content = generate_pdf(parsed_invoice)

    pdf_content
  end

  # Verifica se il file è un P7M
  def self.is_p7m_file?(content_type)
    [ "application/pkcs7-mime", "application/x-pkcs7-mime" ].include?(content_type) ||
    content_type&.include?("p7m")
  end

  # Decrittazione file P7M
  def self.decrypt_p7m(p7m_content)
    require "openssl"
    require "base64"

    begin
      Rails.logger.info "Tentativo di decrittazione file P7M (#{p7m_content.length} bytes)"

      # Strategia 1: Prova con PKCS7 direttamente
      result = extract_with_pkcs7(p7m_content)
      return result if result && !result.empty? && result.include?("<?xml")

      # Strategia 2: Prova interpretando come S/MIME
      result = extract_with_smime(p7m_content)
      return result if result && !result.empty? && result.include?("<?xml")

      # Strategia 3: Prova con diversi encoding
      result = extract_with_different_encodings(p7m_content)
      return result if result && !result.empty? && result.include?("<?xml")

      # Strategia 4: Cerca XML direttamente nel contenuto raw
      result = extract_xml_from_raw_content(p7m_content)
      return result if result && !result.empty?

      Rails.logger.warn "Impossibile decrittare il file P7M con nessuna strategia, restituisco il contenuto originale"
      p7m_content
    rescue => e
      Rails.logger.error "Errore durante la decrittazione P7M: #{e.message}"
      Rails.logger.error e.backtrace.join("\n")
      # In caso di errore, restituisce il contenuto originale
      p7m_content
    end
  end

  # Estrazione usando PKCS7
  def self.extract_with_pkcs7(p7m_content)
    # Supporta BER indefinite-length convertendo prima in DER
    begin
      asn1_objs = OpenSSL::ASN1.decode_all(p7m_content)
      if asn1_objs && asn1_objs.first
        p7m_content = asn1_objs.first.to_der
        Rails.logger.info "BER->DER: convertito indefinite-length prima di PKCS7"
      end
    rescue => e
      Rails.logger.debug "BER->DER fallback failed: #{e.message}"
    end
    begin
      # Prova prima con il contenuto così com'è
      pkcs7 = OpenSSL::PKCS7.new(p7m_content)

      if pkcs7.type == "signed"
        content = pkcs7.data
        Rails.logger.info "PKCS7 decrittato con successo (tipo: signed)"
        return content if content && content.include?("<?xml")
      elsif pkcs7.type == "enveloped"
        Rails.logger.info "File P7M è di tipo enveloped (crittografato), necessaria chiave privata"
      end
    rescue OpenSSL::PKCS7::PKCS7Error => e
      Rails.logger.debug "Errore PKCS7 diretto: #{e.message}"

      # Strategia 1a: tenta di decodificare BER indefinite-length con ASN1.decode_all
      begin
        Rails.logger.info "Tentativo di decodifica BER(indefinite) con ASN1.decode_all"
        asn1_objects = OpenSSL::ASN1.decode_all(p7m_content)
        if asn1_objects && asn1_objects.first
          der_data = asn1_objects.first.to_der
          pkcs7 = OpenSSL::PKCS7.new(der_data)
          if pkcs7.type == "signed"
            content = pkcs7.data
            Rails.logger.info "PKCS7 BER->DER decrittato con successo"
            return content if content && content.include?("<?xml")
          end
        end
      rescue => ber_e
        Rails.logger.debug "Errore BER->DER extraction: #{ber_e.message}"
      end
    end

    # Prova con formato DER se non funziona direttamente
    begin
      # Se il contenuto inizia con caratteri stampabili, potrebbe essere in base64
      if p7m_content.start_with?("-----BEGIN")
        # Rimuovi header e footer PEM e decodifica base64
        content_lines = p7m_content.lines
        content_lines = content_lines.reject { |line| line.start_with?("-----") }
        base64_content = content_lines.join.gsub(/\s/, "")
        binary_content = Base64.decode64(base64_content)

        pkcs7 = OpenSSL::PKCS7.new(binary_content)
        if pkcs7.type == "signed"
          content = pkcs7.data
          Rails.logger.info "PKCS7 decrittato con successo da formato PEM"
          return content if content && content.include?("<?xml")
        end
      end
    rescue => e
      Rails.logger.debug "Errore PKCS7 con formato PEM: #{e.message}"
    end

    nil
  end

  # Estrazione usando S/MIME
  def self.extract_with_smime(p7m_content)
    begin
      # Prova a interpretare come messaggio S/MIME
      if p7m_content.include?("Content-Type:") || p7m_content.start_with?("MIME-Version:")
        # È un messaggio S/MIME completo
        pkcs7 = OpenSSL::PKCS7.read_smime(p7m_content)
        if pkcs7
          content = pkcs7.data
          Rails.logger.info "S/MIME decrittato con successo"
          return content if content && content.include?("<?xml")
        end
      end
    rescue => e
      Rails.logger.debug "Errore S/MIME: #{e.message}"
    end

    nil
  end

  # Prova con diversi encoding
  def self.extract_with_different_encodings(p7m_content)
    encodings = [ "UTF-8", "ISO-8859-1", "ASCII-8BIT" ]

    encodings.each do |encoding|
      begin
        content = p7m_content.force_encoding(encoding)

        # Cerca pattern XML
        if content.include?("<?xml") && content.include?("</FatturaElettronica>")
          start_pos = content.index("<?xml")
          end_pos = content.rindex("</FatturaElettronica>") + "</FatturaElettronica>".length
          result = content[start_pos...end_pos]

          # Verifica che sia XML valido
          if result.length > 50 # Almeno una dimensione minima ragionevole
            Rails.logger.info "XML estratto con encoding #{encoding}"
            return result
          end
        end
      rescue => e
        Rails.logger.debug "Errore con encoding #{encoding}: #{e.message}"
      end
    end

    nil
  end

  # Estrazione XML dal contenuto raw
  def self.extract_xml_from_raw_content(p7m_content)
    begin
      data = p7m_content.dup.force_encoding("ASCII-8BIT")
      # Regex per start/end tag di FatturaElettronica con namespace opzionale
      start_regex = /<(?:(?:\w+:)?FatturaElettronica)\b/
      end_regex = /<\/(?:(?:\w+:)?FatturaElettronica)>/
      start_match = data.match(start_regex)
      end_match = data.match(end_regex)
      if start_match && end_match
        start_pos = start_match.begin(0)
        xml_decl = data.rindex("<?xml", start_pos)
        start_pos = xml_decl if xml_decl
        end_pos = end_match.end(0)
        result = data[start_pos...end_pos]
        # Rimuovi eventuali caratteri non stampabili ai bordi e caratteri di controllo
        result = result.gsub(/\A[^<]*/, "").gsub(/[^>]*\z/, "")
        result = result.gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/, "")
        Rails.logger.info "Raw regex extraction: trovata FatturaElettronica, pulita da caratteri binari"
        return result if result.length > 20
      end
      # Fallback con tag statici
      start_tags = [ "<?xml", "<ns3:FatturaElettronica", "<p:FatturaElettronica" ]
      close_tags = [ "</FatturaElettronica>", "</ns3:FatturaElettronica>", "</p:FatturaElettronica>" ]
      start_tag = start_tags.find { |tag| data.include?(tag) }
      end_tag = close_tags.find { |tag| data.include?(tag) }
      if start_tag && end_tag
        start_pos = data.index(start_tag)
        end_pos = data.rindex(end_tag) + end_tag.length
        result = data[start_pos...end_pos]
        result = result.gsub(/\A[^<]*/, "").gsub(/[^>]*\z/, "")
        result = result.gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/, "")
        Rails.logger.info "Raw fallback extraction: XML pulito da caratteri binari"
        return result if result.length > 20
      end
    rescue => e
      Rails.logger.debug "Errore estrazione raw: #{e.message}"
    end
    nil
  end

  # Verifica se un file è una fattura elettronica basandosi su content type o nome file
  def self.electronic_invoice?(content_type, filename = nil)
    is_xml_type = [ "application/xml", "text/xml", "application/pkcs7-mime", "application/x-pkcs7-mime" ].include?(content_type)
    return true if is_xml_type

    if filename.present?
      fn = filename.to_s.downcase
      return true if fn.end_with?(".xml", ".xml.p7m", ".p7m")
    end

    false
  end

  # Genera il nome del file PDF basandosi sul nome originale
  def self.generate_pdf_filename(original_filename)
    filename = original_filename.to_s
    if filename.match?(/\.(xml|xml\.p7m)$/i)
      filename.gsub(/\.(xml|xml\.p7m)$/i, "_fattura.pdf")
    else
      "#{filename}_fattura.pdf"
    end
  end

  private

  # Parsing della fattura elettronica XML
  def self.parse_xml(xml_content)
    return {} if xml_content.blank?

    require "nokogiri"

    doc = Nokogiri::XML(xml_content)
    return {} if doc.root.nil?

    doc.remove_namespaces! # Rimuove i namespace per semplificare il parsing

    invoice_data = {}

    # Estrazione dati del fornitore
    supplier_node = doc.at("CedentePrestatore//DatiAnagrafici")
    if supplier_node
      invoice_data[:supplier] = {
        vat_number: extract_vat_number(doc, "CedentePrestatore"),
        fiscal_code: extract_fiscal_code(doc, "CedentePrestatore"),
        name: extract_name(supplier_node),
        address: extract_address(doc.at("CedentePrestatore//Sede"))
      }
    end

    # Estrazione dati del cliente
    customer_node = doc.at("CessionarioCommittente//DatiAnagrafici")
    if customer_node
      invoice_data[:customer] = {
        vat_number: extract_vat_number(doc, "CessionarioCommittente"),
        fiscal_code: extract_fiscal_code(doc, "CessionarioCommittente"),
        name: extract_name(customer_node),
        address: extract_address(doc.at("CessionarioCommittente//Sede"))
      }
    end

    # Estrazione dati generali della fattura
    general_data = doc.at("DatiGeneraliDocumento")
    if general_data
      invoice_data[:general] = {
        number: general_data.at("Numero")&.text,
        date: general_data.at("Data")&.text,
        currency: general_data.at("Divisa")&.text || "EUR",
        total_amount: general_data.at("ImportoTotaleDocumento")&.text&.to_f || 0
      }
    end

    # Estrazione righe della fattura
    lines = extract_invoice_lines(doc)
    invoice_data[:lines] = lines if lines.any?

    # Estrazione riepilogo IVA
    vat_summary = extract_vat_summary(doc)
    invoice_data[:vat_summary] = vat_summary if vat_summary.any?

    invoice_data
  rescue => e
    Rails.logger.error "Errore nel parsing XML della fattura: #{e.message}"
    {}
  end

  # Genera il PDF della fattura con HexaPDF
  def self.generate_pdf(invoice_data)
    require "hexapdf"

    composer = HexaPDF::Composer.new(page_size: :A4, margin: 40)
    composer.style(:base, font: "Helvetica", font_size: 10)

    # Header
    generate_header(composer)

    # Informazioni generali
    generate_general_info(composer, invoice_data[:general]) if invoice_data[:general]

    # Dati fornitore
    generate_supplier_info(composer, invoice_data[:supplier]) if invoice_data[:supplier]

    # Dati cliente
    generate_customer_info(composer, invoice_data[:customer]) if invoice_data[:customer]

    # Righe della fattura
    generate_invoice_lines(composer, invoice_data[:lines]) if invoice_data[:lines]&.any?

    # Riepilogo IVA
    generate_vat_summary(composer, invoice_data[:vat_summary]) if invoice_data[:vat_summary]&.any?

    # Totale
    generate_total(composer, invoice_data[:general]) if invoice_data[:general]&.dig(:total_amount)

    io = StringIO.new
    composer.write(io, optimize: true)
    io.string
  end

  # Estrae il numero di partita IVA
  def self.extract_vat_number(doc, section)
    country = doc.at("#{section}//IdPaese")&.text.to_s.strip
    code = doc.at("#{section}//IdCodice")&.text.to_s.strip
    "#{country}#{code}"
  end

  # Estrae il codice fiscale
  def self.extract_fiscal_code(doc, section)
    doc.at("#{section}//CodiceFiscale")&.text.to_s.strip
  end

  # Estrae il nome (denominazione o nome/cognome)
  def self.extract_name(node)
    return node.at("Denominazione")&.text if node.at("Denominazione")

    nome = node.at("Nome")&.text
    cognome = node.at("Cognome")&.text
    "#{nome} #{cognome}".strip if nome || cognome
  end

  # Estrae l'indirizzo completo
  def self.extract_address(address_node)
    return "" unless address_node

    address_parts = []
    address_parts << address_node.at("Indirizzo")&.text
    address_parts << address_node.at("CAP")&.text
    address_parts << address_node.at("Comune")&.text
    address_parts << address_node.at("Provincia")&.text
    address_parts << address_node.at("Nazione")&.text

    address_parts.compact.reject(&:blank?).join(", ")
  end

  # Estrae le righe della fattura
  def self.extract_invoice_lines(doc)
    lines = []
    doc.xpath("//DettaglioLinee").each do |line|
      lines << {
        description: line.at("Descrizione")&.text,
        quantity: line.at("Quantita")&.text&.to_f || 1,
        unit_price: line.at("PrezzoUnitario")&.text&.to_f || 0,
        total: line.at("PrezzoTotale")&.text&.to_f || 0,
        vat_rate: line.at("AliquotaIVA")&.text&.to_f || 0
      }
    end
    lines
  end

  # Estrae il riepilogo IVA
  def self.extract_vat_summary(doc)
    summary = []
    doc.xpath("//DatiRiepilogo").each do |vat_summary|
      summary << {
        vat_rate: vat_summary.at("AliquotaIVA")&.text&.to_f || 0,
        taxable_amount: vat_summary.at("ImponibileImporto")&.text&.to_f || 0,
        vat_amount: vat_summary.at("Imposta")&.text&.to_f || 0
      }
    end
    summary
  end

  # Genera l'header del PDF
  def self.generate_header(composer)
    composer.text("FATTURA ELETTRONICA",
                  font: "Helvetica bold",
                  font_size: 18,
                  text_align: :center,
                  margin: [ 0, 0, 20, 0 ])
  end

  # Genera le informazioni generali
  def self.generate_general_info(composer, general_data)
    composer.formatted_text([
      { text: "Numero: ", font: "Helvetica bold", font_size: 11 },
      { text: "#{general_data[:number]}\n", font_size: 11 },
      { text: "Data: ", font: "Helvetica bold", font_size: 11 },
      { text: "#{general_data[:date]}\n", font_size: 11 },
      { text: "Valuta: ", font: "Helvetica bold", font_size: 11 },
      { text: "#{general_data[:currency]}", font_size: 11 }
    ], margin: [ 0, 0, 15, 0 ])
  end

  # Genera le informazioni del fornitore
  def self.generate_supplier_info(composer, supplier_data)
    items = [
      { text: "FORNITORE\n", font: "Helvetica bold", font_size: 12 },
      { text: "#{supplier_data[:name]}\n", font_size: 10 }
    ]
    items << { text: "P.IVA: #{supplier_data[:vat_number]}\n", font_size: 9 } if supplier_data[:vat_number].present?
    items << { text: "C.F.: #{supplier_data[:fiscal_code]}\n", font_size: 9 } if supplier_data[:fiscal_code].present? && supplier_data[:fiscal_code] != supplier_data[:vat_number]
    items << { text: "#{supplier_data[:address]}\n", font_size: 9 } if supplier_data[:address].present?
    composer.formatted_text(items, margin: [ 0, 0, 12, 0 ])
  end

  # Genera le informazioni del cliente
  def self.generate_customer_info(composer, customer_data)
    items = [
      { text: "CLIENTE\n", font: "Helvetica bold", font_size: 12 },
      { text: "#{customer_data[:name]}\n", font_size: 10 }
    ]
    items << { text: "P.IVA: #{customer_data[:vat_number]}\n", font_size: 9 } if customer_data[:vat_number].present?
    items << { text: "C.F.: #{customer_data[:fiscal_code]}\n", font_size: 9 } if customer_data[:fiscal_code].present? && customer_data[:fiscal_code] != customer_data[:vat_number]
    items << { text: "#{customer_data[:address]}\n", font_size: 9 } if customer_data[:address].present?
    composer.formatted_text(items, margin: [ 0, 0, 15, 0 ])
  end

  # Genera le righe della fattura
  def self.generate_invoice_lines(composer, lines)
    return unless lines&.any?

    composer.text("DETTAGLIO", font: "Helvetica bold", font_size: 12, margin: [ 0, 0, 8, 0 ])

    table_data = [ [ "Descrizione", "Qta", "Prezzo Unit.", "Totale", "IVA%" ] ]
    lines.each do |line|
      table_data << [
        line[:description] || "",
        line[:quantity]&.to_s || "1",
        sprintf("€ %.2f", line[:unit_price] || 0),
        sprintf("€ %.2f", line[:total] || 0),
        "#{line[:vat_rate] || 0}%"
      ]
    end

    cell_styler = lambda do |cell|
      if cell.row == 0
        cell.style.font = "Helvetica bold"
        cell.style.background_color = "f0f0f0"
      end
      cell.style.text_align = :right if cell.column >= 1
      cell.style.border(width: 0.5, color: "cccccc")
      cell.style.padding = [ 4, 6, 4, 6 ]
    end

    composer.table(table_data, column_widths: [ -45, -10, -15, -15, -15 ], cell_style: cell_styler)
    composer.text("", margin: [ 0, 0, 15, 0 ])
  end

  # Genera il riepilogo IVA
  def self.generate_vat_summary(composer, vat_summary)
    return unless vat_summary&.any?

    composer.text("RIEPILOGO IVA", font: "Helvetica bold", font_size: 12, margin: [ 0, 0, 8, 0 ])

    vat_table_data = [ [ "Aliquota", "Imponibile", "Imposta" ] ]
    vat_summary.each do |vat|
      vat_table_data << [
        "#{vat[:vat_rate]}%",
        sprintf("€ %.2f", vat[:taxable_amount] || 0),
        sprintf("€ %.2f", vat[:vat_amount] || 0)
      ]
    end

    cell_styler = lambda do |cell|
      if cell.row == 0
        cell.style.font = "Helvetica bold"
        cell.style.background_color = "f0f0f0"
      end
      cell.style.text_align = :right if cell.column >= 1
      cell.style.border(width: 0.5, color: "cccccc")
      cell.style.padding = [ 4, 6, 4, 6 ]
    end

    composer.table(vat_table_data, column_widths: [ -33, -33, -34 ], cell_style: cell_styler)
    composer.text("", margin: [ 0, 0, 15, 0 ])
  end

  # Genera il totale
  def self.generate_total(composer, general_data)
    composer.text(sprintf("TOTALE FATTURA: € %.2f", general_data[:total_amount] || 0),
                  font: "Helvetica bold",
                  font_size: 14,
                  text_align: :right,
                  margin: [ 0, 0, 15, 0 ])
  end
end
