# frozen_string_literal: true

require "net/http"
require "uri"

module BsiFetcher
  # Thin POST with a crawler UA and a retry budget sized for the search
  # CDN: transient 5xx and rate-limit answers back off before the fetch
  # gives up. JSON in, parsed JSON out — the only remote shape this repo
  # consumes.
  module Json
    USER_AGENT = "Mozilla/5.0 (relaton-data-bsi crawler)".freeze
    RETRY_DELAYS = [2, 4, 8, 16, 30].freeze

    module_function

    # @param url [String]
    # @param body [Hash] sent as the JSON request body
    # @return [Hash] the parsed response
    def post_json(url, body)
      uri = URI(url)
      Net::HTTP.start(uri.host, uri.port, use_ssl: true) do |http|
        req = Net::HTTP::Post.new(uri)
        req["User-Agent"] = USER_AGENT
        req["x-algolia-application-id"] = Catalog::APP_ID
        req["x-algolia-api-key"] = Catalog::API_KEY
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(body)
        RETRY_DELAYS.each_with_index do |delay, i|
          begin
            res = http.request(req)
            raise "HTTP #{res.code} for #{url}" unless res.is_a?(Net::HTTPSuccess)

            return JSON.parse(res.body)
          rescue StandardError
            raise if i == RETRY_DELAYS.size - 1

            sleep delay
          end
        end
      end
    end
  end
end
