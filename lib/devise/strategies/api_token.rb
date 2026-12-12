module Devise
  module Strategies
    class ApiToken < Warden::Strategies::Base
      BEARER_PATTERN = /\ABearer\s+(\S+)\z/i

      def store?
        false
      end

      def valid?
        bearer_token.present?
      end

      def authenticate!
        token = ::ApiToken.authenticate(bearer_token)
        if token
          env["rimborsi.api_token"] = token
          token.touch_last_used!
          success!(token.user)
        else
          fail!(:invalid_api_token)
        end
      end

      private

      def bearer_token
        auth_header = env["HTTP_AUTHORIZATION"].to_s
        match = auth_header.match(BEARER_PATTERN)
        match ? match[1] : nil
      end
    end
  end
end
