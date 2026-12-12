class User < ApplicationRecord
  # Include default devise modules. Others available are:
  # :confirmable, :lockable, :timeoutable, :trackable and :omniauthable
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable

  # Callbacks per prevenire eliminazione se ci sono rimborsi
  before_destroy :check_associated_reimboursements
  before_create :set_default_locale

  # Associations
  has_many :bank_accounts, dependent: :destroy
  has_many :vehicles, dependent: :destroy
  has_many :reimboursements, dependent: :destroy
  has_many :notes, dependent: :destroy
  has_many :expenses, through: :reimboursements
  has_many :api_tokens, dependent: :destroy
  has_many :mcp_idempotency_keys, dependent: :destroy

  # Validations
  validates :name, presence: true, length: { minimum: 2, maximum: 50 }
  validates :surname, presence: true, length: { minimum: 2, maximum: 50 }

  # Validazione telefono (opzionale ma se presente deve essere valido, senza spazi e senza prefisso)
  validates :telephone, format: {
    with: /\A[0-9]{6,13}\z/
  }, allow_blank: true

  # Validazione codice fiscale italiano (obbligatorio e deve essere valido)
  validates :fiscal_code, presence: true, uniqueness: { case_sensitive: false }
  #  format: { with: /\A[A-Z]{6}[0-9]{2}[A-Z][0-9]{2}[A-Z][0-9]{3}[A-Z]\z/, message: "deve essere un codice fiscale italiano valido (16 caratteri alfanumerici)" },

  # Validazione email più rigorosa
  validates :email, format: {
    with: /\A[a-zA-Z0-9.!#$%&'*+\/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*\z/
  }

  # Validazione locale dinamica basata sulle lingue disponibili
  validate :validate_locale

  # Metodi per gestire il conto predefinito
  def default_account
    default_bank_account
  end

  def default_bank_account
    bank_accounts.find_by(default: true)
  end

  def default_vehicle
    vehicles.find_by(default: true)
  end

  def has_default_account?
    default_account.present?
  end

  # Metodi per la gestione delle novità (whats_new)
  def seen_latest_whats_new?
    seen_whats_new_version == Rimborsi::VERSION
  end

  def dismiss_whats_new!(version = Rimborsi::VERSION)
    update_column(:seen_whats_new_version, version.to_s)
  end

  # Metodo per verificare se l'utente può essere eliminato
  def can_be_deleted?
    reimboursements.count == 0
  end

  # Metodo per disattivare/attivare l'utente
  def deactivate!
    update!(active: false)
  end

  def activate!
    update!(active: true)
  end

  # Override del metodo devise per controllare se l'account è attivo
  def active_for_authentication?
    super && active?
  end

  # Messaggio per account disattivato
  def inactive_message
    active? ? super : :account_inactive
  end

  private

  def set_default_locale
    self.locale ||= I18n.default_locale.to_s
  end

  def validate_locale
    return if locale.blank?

    supported = I18n.available_locales.map(&:to_s)
    unless supported.include?(locale.to_s)
      connector = I18n.locale == :it ? " o " : " or "
      formatted_locales = supported.map { |l| "'#{l}'" }.to_sentence(
        two_words_connector: connector,
        last_word_connector: connector
      )
      errors.add(:locale, :inclusion, locales: formatted_locales)
    end
  end

  def check_associated_reimboursements
    if reimboursements.any?
      errors.add(:base, "Impossibile eliminare l'utente: ha dei rimborsi associati")
      throw(:abort)
    end
  end

  # Normalizza il codice fiscale in maiuscolo prima della validazione
  def normalize_fiscal_code
    self.fiscal_code = fiscal_code.upcase if fiscal_code.present?
  end
end
