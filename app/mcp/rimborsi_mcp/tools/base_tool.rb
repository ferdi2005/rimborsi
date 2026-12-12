module RimborsiMcp
  module Tools
    class BaseTool < MCP::Tool
      ALLOWED_ATTACHMENT_TYPES = %w[
        image/jpeg image/jpg image/png image/gif image/bmp image/tiff image/webp
        application/pdf
        application/xml text/xml
        application/pkcs7-mime application/x-pkcs7-mime
      ].freeze

      ALLOWED_ATTACHMENT_EXTENSIONS = %w[
        .jpg .jpeg .png .gif .bmp .tiff .webp .pdf .xml .p7m
      ].freeze

      ALLOWED_BANK_RECEIPT_TYPES = %w[
        image/jpeg image/jpg image/png image/gif image/bmp image/tiff image/webp
        application/pdf
      ].freeze

      ALLOWED_BANK_RECEIPT_EXTENSIONS = %w[
        .jpg .jpeg .png .gif .bmp .tiff .webp .pdf
      ].freeze

      MAX_ATTACHMENT_BYTES = 20.megabytes
      EDITABLE_REIMBURSEMENT_STATUSES = %w[draft created waiting].freeze

      class McpToolError < StandardError
        attr_reader :details

        def initialize(message, details: nil)
          super(message)
          @details = details
        end
      end

      class << self
        def current_user(server_context)
          user = server_context&.dig(:user)
          raise McpToolError, "Authenticated user is missing" unless user

          user
        end

        def api_token(server_context)
          server_context&.dig(:api_token)
        end

        def require_scope!(server_context, scope)
          token = api_token(server_context)
          return if token.nil? || token.allows?(scope)

          raise McpToolError, "API token lacks required scope: #{scope}"
        end

        def json_response(payload)
          MCP::Tool::Response.new(
            [ { type: "text", text: payload.to_json } ]
          )
        end

        def error_response(message, errors: nil)
          payload = { error: message }
          payload[:errors] = errors if errors.present?

          MCP::Tool::Response.new(
            [ { type: "text", text: payload.to_json } ],
            error: true
          )
        end

        def handle_mcp_errors
          yield
        rescue McpToolError => e
          error_response(e.message, errors: e.details)
        rescue ActiveRecord::RecordNotFound => e
          error_response("Record not found: #{e.model}")
        rescue ActiveSupport::MessageVerifier::InvalidSignature
          error_response("Invalid or expired signed blob ID")
        end

        def reimbursement_url(reimboursement, server_context)
          base = server_context&.dig(:base_url).to_s.sub(%r{/\z}, "")
          return "/reimbursement/#{reimboursement.id}" if base.blank?

          "#{base}/reimbursement/#{reimboursement.id}"
        end

        def find_user_reimbursement!(user, reimbursement_id)
          user.reimboursements.find(reimbursement_id)
        end

        def ensure_reimbursement_editable!(reimboursement)
          return if reimboursement.status.in?(EDITABLE_REIMBURSEMENT_STATUSES)

          raise McpToolError, "Reimbursement ##{reimboursement.id} cannot be edited in status '#{reimboursement.status}'"
        end

        def resolve_unattached_blob!(signed_id, label:)
          blob = ActiveStorage::Blob.find_signed!(signed_id)

          if ActiveStorage::Attachment.where(blob_id: blob.id).exists?
            raise McpToolError, "#{label} blob is already attached to another record"
          end

          unless blob.service.exist?(blob.key)
            raise McpToolError, "#{label} file has not been uploaded to the direct upload URL yet"
          end

          blob
        end

        def resolve_user_or_unattached_blob!(signed_id, user:)
          blob = ActiveStorage::Blob.find_signed!(signed_id)
          attachments = ActiveStorage::Attachment.where(blob_id: blob.id)

          if attachments.exists?
            owned = attachments.where(record_type: "Expense")
                               .joins("INNER JOIN expenses ON expenses.id = active_storage_attachments.record_id INNER JOIN reimboursements ON reimboursements.id = expenses.reimboursement_id")
                               .where(reimboursements: { user_id: user.id })
                               .exists?
            raise McpToolError, "You do not have access to this blob" unless owned
          end

          unless blob.service.exist?(blob.key)
            raise McpToolError, "File has not been uploaded to the direct upload URL yet"
          end

          blob
        end

        def serialize_reimbursement(reimboursement, server_context, include_expenses: false)
          data = {
            id: reimboursement.id,
            status: reimboursement.status,
            status_name: reimboursement.status_name,
            fund: reimboursement.fund ? { id: reimboursement.fund.id, name: reimboursement.fund.name } : nil,
            project: reimboursement.project,
            role: reimboursement.role,
            role_display: reimboursement.display_role,
            role_other: reimboursement.role_other,
            bank_account: if reimboursement.bank_account
                            {
                              id: reimboursement.bank_account.id,
                              owner: reimboursement.bank_account.owner,
                              iban: reimboursement.bank_account.iban,
                              bank_name: reimboursement.bank_account.bank_name
                            }
                          end,
            total_amount: reimboursement.total_amount.to_f.round(2),
            gross_total_amount: reimboursement.gross_total_amount.to_f.round(2),
            denied_amount: reimboursement.denied_amount.to_f.round(2),
            expenses_count: reimboursement.expenses.size,
            can_be_edited: reimboursement.status.in?(EDITABLE_REIMBURSEMENT_STATUSES),
            created_at: reimboursement.created_at&.iso8601,
            updated_at: reimboursement.updated_at&.iso8601,
            url: reimbursement_url(reimboursement, server_context)
          }

          if include_expenses
            data[:expenses] = reimboursement.expenses.order(:id).map { |exp| serialize_expense(exp) }
            data[:notes] = reimboursement.notes.includes(:user).order(:created_at).map do |note|
              {
                id: note.id,
                author: [ note.user&.name, note.user&.surname ].compact.join(" "),
                text: note.text,
                status_change: note.status_change,
                created_at: note.created_at&.iso8601
              }
            end
          end

          data
        end

        def serialize_expense(expense)
          payload = {
            id: expense.id,
            status: expense.status,
            status_name: expense.status_name,
            purpose: expense.purpose,
            date: expense.date&.iso8601,
            amount: expense.amount&.to_f&.round(2),
            requested_amount: expense.requested_amount&.to_f&.round(2),
            car: expense.car?,
            attachment: serialize_attachment(expense.attachment),
            bank_receipt_attachment: serialize_attachment(expense.bank_receipt_attachment),
            has_invoice_pdf: expense.pdf_attachment.attached?
          }

          if expense.car?
            payload.merge!(
              vehicle_id: expense.vehicle_id,
              vehicle_name: expense.vehicle&.display_name,
              calculation_date: expense.calculation_date&.iso8601,
              departure: expense.departure,
              arrival: expense.arrival,
              distance: expense.distance,
              return_trip: expense.return_trip?,
              quota_capitale: expense.quota_capitale&.to_f,
              carburante: expense.carburante&.to_f,
              pneumatici: expense.pneumatici&.to_f,
              manutenzione: expense.manutenzione&.to_f
            )
          end

          payload
        end

        def serialize_attachment(attachment)
          return nil unless attachment.attached?

          {
            filename: attachment.filename.to_s,
            content_type: attachment.content_type,
            byte_size: attachment.byte_size
          }
        end

        def collect_validation_errors(reimboursement)
          errors = []
          reimboursement.errors.each do |err|
            errors << { field: err.attribute.to_s, message: err.full_message }
          end

          reimboursement.expenses.reject(&:marked_for_destruction?).each_with_index do |expense, idx|
            next if expense.errors.empty?

            expense.errors.each do |err|
              errors << {
                expense_id: expense.id,
                expense_index: idx + 1,
                field: err.attribute.to_s,
                message: err.full_message
              }
            end
          end

          errors
        end

        def parse_date!(date_str, field_name:)
          Date.iso8601(date_str.to_s)
        rescue ArgumentError
          raise McpToolError, "Invalid date format for '#{field_name}': expected YYYY-MM-DD"
        end

        def resolve_active_fund!(fund_id)
          fund = Fund.find(fund_id)
          raise McpToolError, "Fund ##{fund_id} is inactive" unless fund.active?

          fund
        end

        def resolve_user_bank_account!(user, bank_account_id)
          user.bank_accounts.find(bank_account_id)
        end

        def validate_role!(role)
          return if role.blank? || Reimboursement.roles.key?(role.to_s)

          raise McpToolError, "Invalid role '#{role}'. Allowed values: #{Reimboursement.roles.keys.join(', ')}"
        end

        def capture_new_notes(reimboursement)
          last_note_id = reimboursement.notes.maximum(:id) || 0
          result = yield
          warnings = reimboursement.notes.where("id > ?", last_note_id).order(:id).pluck(:text)
          [ result, warnings ]
        end

        def duplicate_warnings_for(reimboursement)
          reimboursement.notes.where("text LIKE ?", "Attenzione! Sono presenti dei file duplicati:%").order(:id).pluck(:text)
        end

        def with_idempotency(user, idempotency_key)
          result = McpIdempotencyKey.fetch_or_store(user: user, tool_name: name_value, key: idempotency_key) do
            yield
          end

          if result.is_a?(Hash) && result[:_skip_idempotency]
            error_response(result[:error], errors: result[:errors])
          else
            json_response(result)
          end
        end
      end
    end
  end
end
