module RimborsiMcp
  module RateLimiter
    TOKEN_LIMIT = 120
    WINDOW_SECONDS = 60

    @mutex = Mutex.new
    @store = ActiveSupport::Cache::MemoryStore.new

    def self.check!(key:, limit:, period: WINDOW_SECONDS)
      now = Time.now.to_f
      window = (now / period).to_i
      cache_key = "#{key}:#{window}"

      @mutex.synchronize do
        count = @store.read(cache_key).to_i
        if count >= limit
          retry_after = ((window + 1) * period - now).ceil.clamp(1, period)
          return [ false, retry_after ]
        end

        @store.write(cache_key, count + 1, expires_in: period + 5)
        [ true, 0 ]
      end
    end

    def self.reset!
      @mutex.synchronize { @store.clear }
    end
  end
end
