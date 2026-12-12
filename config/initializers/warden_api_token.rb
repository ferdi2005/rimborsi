require Rails.root.join("lib/devise/strategies/api_token")

Warden::Strategies.add(:api_token, Devise::Strategies::ApiToken)
