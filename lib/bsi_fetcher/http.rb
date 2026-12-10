# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module BsiFetcher
  # Thin POST with a crawler UA and a retry budget sized for the search
  # CDN: transient 5xx and rate-limit answers back off before the fetch
  # gives up. JSON in, parsed JSON out — the only remote shape this repo
  # consumes. One persistent TLS session serves the whole walk (the
  # partitioning costs hundreds of queries; a handshake per query would
  # dominate the crawl); a session the server has closed is reopened by
  # the retry below.
  module Json
    USER_AGENT = "Mozilla/5.0 (relaton-data-bsi crawler)".freeze
    RETRY_DELAYS = [2, 4, 8, 16, 30].freeze

    module_function

    # @param url [String]
    # @param body [Hash] sent as the JSON request body
    # @return [Hash] the parsed response
    def post_json(url, body)
      RETRY_DELAYS.each_with_index do |delay, i|
        begin
          res = session.request(request_for(url, body))
          raise "HTTP #{res.code} for #{url}" unless res.is_a?(Net::HTTPSuccess)

          return JSON.parse(res.body)
        rescue StandardError
          # The CDN's non-success answers (5xx, throttling) retry like a
          # network failure; any error also invalidates the persistent
          # session, which may be the failure itself.
          drop_session
          raise if i == RETRY_DELAYS.size - 1

          sleep delay
        end
      end
    end

    def request_for(url, body)
      req = Net::HTTP::Post.new(URI(url).request_uri)
      req["User-Agent"] = USER_AGENT
      req["x-algolia-application-id"] = Catalog::APP_ID
      req["x-algolia-api-key"] = Catalog::API_KEY
      req["Content-Type"] = "application/json"
      req.body = body.to_json
      req
    end

    def session
      @session ||= nil
      @session = Net::HTTP.new(URI(url_root).host, URI(url_root).port).tap do |http|
        http.use_ssl = true
        http.start
      end if @session.nil? || !@session.started?
      @session
    end

    def drop_session
      @session&.finish
    rescue StandardError
      nil
    ensure
      @session = nil
    end

    # The catalog module defines the host; the require order makes the
    # constant unreadable at load time.
    def url_root
      "https://#{Catalog::HOST}"
    end
  end
end
