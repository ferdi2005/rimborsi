module RimborsiMcp
  module Tools
    class CreateUploadUrlTool < BaseTool
      MAX_PENDING_UPLOADS_PER_USER = 30

      tool_name "create_upload_url"
      description "Creates a short-lived ActiveStorage Direct Upload URL and signed_id for a local receipt, electronic invoice (.xml/.xml.p7m), or bank receipt. Upload the raw binary file via `curl -X PUT --data-binary @<file> -H \"Content-Type: <content_type>\" \"<upload_url>\"` (never use -d or -F), then pass signed_id to add_expense or parse_electronic_invoice."
      input_schema(
        properties: {
          filename: { type: "string", maxLength: 255, description: "Original file name including extension (e.g. 'receipt.pdf', 'fattura.xml.p7m')." },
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
          user = current_user(server_context)

          sanitized_filename = sanitize_filename!(filename)
          enforce_pending_upload_quota!(user)

          validate_upload_metadata!(
            filename: sanitized_filename,
            content_type: content_type,
            byte_size: byte_size,
            checksum: checksum,
            purpose: purpose
          )

          blob = ActiveStorage::Blob.create_before_direct_upload!(
            filename: sanitized_filename,
            byte_size: byte_size.to_i,
            checksum: checksum.to_s,
            content_type: content_type.to_s,
            metadata: { uploaded_by_user_id: user.id }
          )

          json_response(
            signed_id: blob.signed_id,
            upload_url: blob.service_url_for_direct_upload,
            method: "PUT",
            headers: blob.service_headers_for_direct_upload,
            expires_in: ActiveStorage.service_urls_expire_in.to_i,
            upload_command_hint: "curl -X PUT --data-binary @<file> -H \"Content-Type: #{content_type}\" \"#{blob.service_url_for_direct_upload}\" (do not use -d or -F)"
          )
        end
      end

      def self.enforce_pending_upload_quota!(user)
        pending_count = ActiveStorage::Blob.unattached
                                           .where("active_storage_blobs.created_at > ?", 24.hours.ago)
                                           .count { |b| b.metadata["uploaded_by_user_id"].to_i == user.id }
        return if pending_count < MAX_PENDING_UPLOADS_PER_USER

        raise McpToolError, "Too many pending unattached uploads (max #{MAX_PENDING_UPLOADS_PER_USER} in 24h)"
      end

      def self.sanitize_filename!(filename)
        raw = filename.to_s.strip
        if raw.blank? || raw.include?("..") || raw.include?("/") || raw.include?("\\")
          raise McpToolError, "Invalid filename: must be a base filename without path separators"
        end

        sanitized = File.basename(raw)
        if sanitized.blank? || sanitized == "." || sanitized == ".."
          raise McpToolError, "Invalid filename"
        end

        sanitized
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
