module RimborsiMcp
  module Tools
    class CreateUploadUrlTool < BaseTool
      tool_name "create_upload_url"
      description "Creates a short-lived ActiveStorage Direct Upload URL and signed_id for a local receipt, electronic invoice (.xml/.xml.p7m), or bank receipt. Upload the raw binary file via HTTP PUT to upload_url with the returned headers, then pass signed_id to add_expense or parse_electronic_invoice."
      input_schema(
        properties: {
          filename: { type: "string", description: "Original file name including extension (e.g. 'receipt.pdf', 'fattura.xml.p7m')." },
          content_type: { type: "string", description: "MIME type (e.g. 'application/pdf', 'image/jpeg', 'application/xml', 'application/pkcs7-mime')." },
          byte_size: { type: "integer", minimum: 1, description: "Exact file size in bytes (max 20971520)." },
          checksum: { type: "string", description: "Base64-encoded MD5 digest of the file (e.g. `openssl md5 -binary file | base64`)." },
          purpose: { type: "string", enum: %w[attachment bank_receipt], description: "Upload target: 'attachment' (default) or 'bank_receipt'." }
        },
        required: %w[filename content_type byte_size checksum]
      )

      def self.call(filename:, content_type:, byte_size:, checksum:, purpose: "attachment", server_context:)
        handle_mcp_errors do
          require_scope!(server_context, "reimbursements:write")
          current_user(server_context)

          validate_upload_metadata!(
            filename: filename,
            content_type: content_type,
            byte_size: byte_size,
            checksum: checksum,
            purpose: purpose
          )

          blob = ActiveStorage::Blob.create_before_direct_upload!(
            filename: filename.to_s,
            byte_size: byte_size.to_i,
            checksum: checksum.to_s,
            content_type: content_type.to_s
          )

          json_response(
            signed_id: blob.signed_id,
            upload_url: blob.service_url_for_direct_upload,
            method: "PUT",
            headers: blob.service_headers_for_direct_upload,
            expires_in: ActiveStorage.service_urls_expire_in.to_i
          )
        end
      end

      def self.validate_upload_metadata!(filename:, content_type:, byte_size:, checksum:, purpose:)
        fn = filename.to_s.downcase
        ext = File.extname(fn)
        ct = content_type.to_s.downcase
        size = byte_size.to_i

        if size <= 0 || size > MAX_ATTACHMENT_BYTES
          raise McpToolError, "File size must be between 1 byte and #{MAX_ATTACHMENT_BYTES / 1.megabyte}MB"
        end

        if checksum.to_s.strip.blank?
          raise McpToolError, "Base64 MD5 checksum is required"
        end

        if purpose.to_s == "bank_receipt"
          unless ALLOWED_BANK_RECEIPT_TYPES.include?(ct) && ALLOWED_BANK_RECEIPT_EXTENSIONS.include?(ext)
            raise McpToolError, "Bank receipt must be an image or PDF (allowed extensions: #{ALLOWED_BANK_RECEIPT_EXTENSIONS.join(', ')})"
          end
        else
          unless ALLOWED_ATTACHMENT_TYPES.include?(ct) && ALLOWED_ATTACHMENT_EXTENSIONS.include?(ext)
            raise McpToolError, "Attachment must be an image, PDF, XML, or .xml.p7m (allowed extensions: #{ALLOWED_ATTACHMENT_EXTENSIONS.join(', ')})"
          end

          if ext == ".p7m" && !fn.include?(".xml.p7m")
            raise McpToolError, "P7M files must have .xml.p7m extension"
          end
        end
      end
    end
  end
end
