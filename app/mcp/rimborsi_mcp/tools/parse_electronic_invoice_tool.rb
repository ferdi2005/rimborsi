module RimborsiMcp
  module Tools
    class ParseElectronicInvoiceTool < BaseTool
      tool_name "parse_electronic_invoice"
      description "Parses an already-uploaded Italian electronic invoice (.xml or .xml.p7m) identified by blob_signed_id and extracts supplier, customer, date, invoice number, total amount, and line items without creating an expense yet."
      input_schema(
        properties: {
          blob_signed_id: { type: "string", description: "Signed blob ID returned by create_upload_url after direct upload." }
        },
        required: [ "blob_signed_id" ]
      )

      def self.call(blob_signed_id:, server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:read")
          user = current_user(server_context)

          blob = resolve_user_or_unattached_blob!(blob_signed_id, user: user)
          unless ElectronicInvoiceHelper.electronic_invoice?(blob.content_type, blob.filename.to_s)
            raise McpToolError, "Blob '#{blob.filename}' is not an electronic invoice (.xml or .xml.p7m)"
          end

          file_content = blob.download
          xml_content =
            if ElectronicInvoiceHelper.is_p7m_file?(blob.content_type) || blob.filename.to_s.downcase.end_with?(".p7m")
              ElectronicInvoiceHelper.decrypt_p7m(file_content)
            else
              file_content
            end

          parsed = ElectronicInvoiceHelper.parse_xml(xml_content)
          if parsed.blank?
            raise McpToolError, "Unable to parse electronic invoice XML from '#{blob.filename}'"
          end

          json_response(
            filename: blob.filename.to_s,
            invoice: parsed
          )
        end
      end
    end
  end
end
