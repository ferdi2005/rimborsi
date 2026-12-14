class Expense < ApplicationRecord
  MAX_AMOUNT = 50_000.00
  MAX_DISTANCE_KM = 10_000
  MAX_CAR_RATE_PER_KM = 10.0
  CAR_FIELDS = %i[
    vehicle_id calculation_date departure arrival distance return_trip
    quota_capitale carburante pneumatici manutenzione
  ].freeze

  belongs_to :reimboursement
  belongs_to :vehicle, optional: true
  belongs_to :fund, optional: true

  has_one_attached :attachment
  has_one_attached :pdf_attachment
  has_one_attached :bank_receipt_attachment

  # Include il concern per la gestione delle fatture elettroniche
  include ElectronicInvoiceProcessor

  # Enumerativo per gli status
  enum :status, {
    created: 0,
    approved: 1,
    denied: 2
  }, prefix: true

  # Validazioni
  validates :amount, presence: true, unless: -> { car? || reimboursement&.status_draft? }
  validates :amount, numericality: { greater_than: 0, less_than_or_equal_to: MAX_AMOUNT }, allow_blank: true
  validates :requested_amount, presence: true, unless: -> { reimboursement&.status_draft? }
  validates :requested_amount, numericality: { greater_than: 0, less_than_or_equal_to: MAX_AMOUNT }, allow_blank: true
  validates :purpose, presence: true, unless: -> { reimboursement&.status_draft? }
  validates :date, presence: true, unless: -> { reimboursement&.status_draft? }

  # Validation: attachment is required only if not car expense
  validates :attachment, presence: true, unless: -> { car? || reimboursement&.status_draft? || status_approved? || status_denied? }

  # Validazione ricevuta bancaria per collaboratori / dipendenti (solo per nuove spese o rimborsi inviati da bozza)
  validate :validate_bank_receipt_for_employee_collaborator,
           if: -> { requires_bank_receipt_validation? }

  # Validazione del formato degli allegati
  validate :validate_attachment_format, if: -> { attachment.attached? }
  validate :validate_bank_receipt_format, if: -> { bank_receipt_attachment.attached? }

  # Validazione che il requested_amount non superi l'amount
  validate :validate_requested_amount_not_exceeding_amount, unless: -> { reimboursement&.status_draft? }

  # Validazioni specifiche per spese auto
  validates :calculation_date, presence: true, if: -> { car? && !reimboursement&.status_draft? }
  validates :departure, presence: true, if: -> { car? && !reimboursement&.status_draft? }
  validates :departure, length: { maximum: 255 }, allow_blank: true
  validates :arrival, presence: true, if: -> { car? && !reimboursement&.status_draft? }
  validates :arrival, length: { maximum: 255 }, allow_blank: true
  validates :distance, presence: true, if: -> { car? && !reimboursement&.status_draft? }
  validates :distance, numericality: { greater_than: 0, less_than_or_equal_to: MAX_DISTANCE_KM }, allow_blank: true, if: :car?
  validates :vehicle, presence: true, if: -> { car? && !reimboursement&.status_draft? }
  %i[quota_capitale carburante pneumatici manutenzione].each do |rate_attr|
    validates rate_attr, presence: true, if: -> { car? && !reimboursement&.status_draft? }
    validates rate_attr, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: MAX_CAR_RATE_PER_KM }, allow_blank: true, if: :car?
  end
  validate :vehicle_must_belong_to_reimboursement_user

  # Normalizza i campi auto se la spesa non è di tipo auto
  before_validation :clear_car_fields_if_not_car, unless: :car?

  # Callback per calcolare automaticamente l'importo per le spese auto
  before_validation :calculate_auto_amount, if: :car?

  # Callback per sincronizzare fondo e progetto dal rimborso se non specificati
  before_validation :sync_fund_from_reimboursement
  before_validation :sync_project_from_reimboursement

  # Callback per impostare requested_amount uguale ad amount se non specificato
  before_validation :set_default_requested_amount

  # Callback per aggiornare lo stato del rimborso quando una spesa viene approvata
  after_update :update_reimboursement_status, if: :saved_change_to_status?

  # Callback per controllare file duplicati in creazione o sostituzione allegato
  before_save :track_attachment_change
  after_save :check_for_duplicate_attachments, if: :attachment_changed_for_duplicate_check?


  def sync_fund_from_reimboursement
    self.fund_id ||= reimboursement&.fund_id
  end

  def sync_project_from_reimboursement
    self.project = reimboursement.project if reimboursement&.project.present? && project.blank?
  end

  def effective_fund
    fund || reimboursement&.fund
  end

  def effective_project
    project.presence || reimboursement&.project
  end


  # Scopes
  scope :car_expenses, -> { where(car: true) }
  scope :non_car_expenses, -> { where(car: false) }
  scope :approved_expenses, -> { where(status: "approved") }
  scope :denied_expenses, -> { where(status: "denied") }

  # Metodi per la traduzione degli status
  def self.status_translations
    statuses.keys.each_with_object({}) do |st, h|
      h[st] = I18n.t("enums.expense.status.#{st}", default: st.humanize)
    end
  end

  def status_name
    self.class.status_translations[status] || status.humanize
  end

  private

  def clear_car_fields_if_not_car
    CAR_FIELDS.each { |field| public_send("#{field}=", nil) }
  end

  def vehicle_must_belong_to_reimboursement_user
    return unless car? && vehicle.present? && reimboursement&.user_id.present?
    return if vehicle.user_id == reimboursement.user_id

    errors.add(:vehicle, :not_owned)
  end

  # Metodo per calcolare l'importo delle spese auto
  def calculate_auto_amount
    return unless car? && quota_capitale && carburante && pneumatici && manutenzione && distance

    # Somma delle quote
    cost_per_km = quota_capitale + carburante + pneumatici + manutenzione

    # Moltiplica per la distanza
    total_distance = distance

    # Se andata e ritorno, moltiplica per 2
    total_distance *= 2 if return_trip?

    # Calcola il totale e dividi sempre per 2
    calculated_amount = (cost_per_km * total_distance) / 2

    self.amount = calculated_amount.round(2)

    # Se requested_amount non è stato ancora impostato o è uguale al vecchio amount, aggiornalo
    if requested_amount.blank? || requested_amount == amount_was
      self.requested_amount = self.amount
    end
  end

  # Imposta requested_amount uguale ad amount se non specificato
  def set_default_requested_amount
    if requested_amount.blank? && amount.present?
      self.requested_amount = amount
    end
  end

  # Validazione che il requested_amount non superi l'amount
  def validate_requested_amount_not_exceeding_amount
    return unless amount.present? && requested_amount.present?

    if requested_amount > amount
      errors.add(:requested_amount, "(€#{requested_amount}) non può essere maggiore dell'importo della spesa (€#{amount})")
    end
  end

  # Validazione del formato dell'allegato
  def validate_attachment_format
    return unless attachment.attached?

    # Tipi MIME consentiti
    allowed_content_types = [
      # Immagini
      "image/jpeg",
      "image/jpg",
      "image/png",
      "image/gif",
      "image/bmp",
      "image/tiff",
      "image/webp",
      # PDF
      "application/pdf",
      # XML
      "application/xml",
      "text/xml",
      # XML.P7M (firma digitale)
      "application/pkcs7-mime",
      "application/x-pkcs7-mime"
    ]

    # Estensioni consentite
    allowed_extensions = %w[.jpg .jpeg .png .gif .bmp .tiff .webp .pdf .xml .p7m]

    content_type = attachment.content_type
    filename = attachment.filename.to_s.downcase
    file_extension = File.extname(filename)

    # Controllo del content type
    unless allowed_content_types.include?(content_type)
      errors.add(:attachment, "deve essere un'immagine, un PDF o un file XML. Formato ricevuto: #{content_type}")
      return
    end

    # Controllo dell'estensione del file
    unless allowed_extensions.include?(file_extension)
      errors.add(:attachment, "deve avere un'estensione valida: #{allowed_extensions.join(', ')}")
      return
    end

    # Controllo dimensione file (massimo 20MB)
    max_size = 20.megabytes
    if attachment.byte_size > max_size
      errors.add(:attachment, "non può essere più grande di #{max_size / 1.megabyte}MB")
    end

    # Controllo specifico per file .p7m
    if file_extension == ".p7m"
      # Verifica che il nome file contenga .xml.p7m
      unless filename.include?(".xml.p7m")
        errors.add(:attachment, "i file P7M devono avere estensione .xml.p7m")
      end
    end
  end

  def requires_bank_receipt_validation?
    return false if car?
    return false if reimboursement&.status_draft?
    return false if status_approved? || status_denied?

    # Applica il controllo per nuove spese o rimborsi inviati ex novo / da bozza
    new_record? || reimboursement&.new_record? || reimboursement&.status_was == "draft" || reimboursement&.role_was != "employee_collaborator"
  end

  # Validazione ricevuta bancaria obbligatoria per dipendenti / collaboratori
  def validate_bank_receipt_for_employee_collaborator
    return unless reimboursement&.role_employee_collaborator?

    unless bank_receipt_attachment.attached?
      errors.add(:bank_receipt_attachment, :required_for_employee_collaborator,
                 message: I18n.t("activerecord.errors.models.expense.attributes.bank_receipt_attachment.required_for_employee_collaborator",
                                 default: "A norma dell'articolo 51, comma 5, del TUIR, i collaboratori devono presentare per ciascuna spesa sia la ricevuta fiscale/fattura sia la relativa ricevuta bancaria"))
    end
  end

  # Validazione del formato della ricevuta bancaria
  def validate_bank_receipt_format
    return unless bank_receipt_attachment.attached?

    allowed_content_types = [
      "image/jpeg",
      "image/jpg",
      "image/png",
      "image/gif",
      "image/bmp",
      "image/tiff",
      "image/webp",
      "application/pdf"
    ]

    allowed_extensions = %w[.jpg .jpeg .png .gif .bmp .tiff .webp .pdf]

    content_type = bank_receipt_attachment.content_type
    filename = bank_receipt_attachment.filename.to_s.downcase
    file_extension = File.extname(filename)

    unless allowed_content_types.include?(content_type)
      errors.add(:bank_receipt_attachment, :invalid_format,
                 message: I18n.t("activerecord.errors.models.expense.attributes.bank_receipt_attachment.invalid_format",
                                 format: content_type,
                                 default: "deve essere un'immagine o un PDF. Formato ricevuto: #{content_type}"))
      return
    end

    unless allowed_extensions.include?(file_extension)
      errors.add(:bank_receipt_attachment, :invalid_extension,
                 message: I18n.t("activerecord.errors.models.expense.attributes.bank_receipt_attachment.invalid_extension",
                                 extensions: allowed_extensions.join(", "),
                                 default: "deve avere un'estensione valida: #{allowed_extensions.join(', ')}"))
      return
    end

    max_size = 20.megabytes
    if bank_receipt_attachment.byte_size > max_size
      errors.add(:bank_receipt_attachment, :too_large,
                 message: I18n.t("activerecord.errors.models.expense.attributes.bank_receipt_attachment.too_large",
                                 max_size: max_size / 1.megabyte,
                                 default: "non può essere più grande di #{max_size / 1.megabyte}MB"))
    end
  end

  # Aggiorna lo stato del rimborso quando una spesa viene approvata
  def update_reimboursement_status
    return unless status_approved? && reimboursement

    # Se questa è la prima spesa approvata e il rimborso è ancora in "created",
    # passa il rimborso a "in_process"
    if reimboursement.status_created? && reimboursement.expenses.status_approved.count == 1
      reimboursement.update_attribute(:status, "in_process")
    end
  end

  def track_attachment_change
    @attachment_changed_for_duplicate_check = attachment_changes["attachment"].present?
  end

  def attachment_changed_for_duplicate_check?
    !!@attachment_changed_for_duplicate_check
  end

  # Controlla se esistono file duplicati e crea una nota
  def check_for_duplicate_attachments
    @attachment_changed_for_duplicate_check = false
    return unless attachment.attached?
    return unless attachment.blob.present?

    current_checksum = attachment.blob.checksum

    # Trova altre spese con lo stesso checksum, escludendo la spesa corrente
    duplicate_expenses = Expense.joins(attachment_attachment: :blob)
                                .where.not(id: id)
                                .where(active_storage_blobs: { checksum: current_checksum })
                                .includes(:reimboursement)

    return if duplicate_expenses.empty?

    # Crea il messaggio con la lista dei file duplicati
    file_list = duplicate_expenses.map do |exp|
      "- #{exp.attachment.filename} (Rimborso ##{exp.reimboursement_id})"
    end.join("\n")

    note_text = "Attenzione! Sono presenti dei file duplicati:\n\n#{file_list}"

    # Crea una nota per il rimborso corrente
    # Usa il primo utente admin disponibile come autore della nota di sistema
    admin_user = User.find_by(admin: true)

    if admin_user && reimboursement
      reimboursement.notes.create!(
        user: admin_user,
        text: note_text
      )
    end
  rescue => e
    Rails.logger.error("Errore nel controllo duplicati: #{e.message}")
  end
end
