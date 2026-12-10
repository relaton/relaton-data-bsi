# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

require "bsi_fetcher/http"

module BsiFetcher
  # Enumerates the BSI catalogue from the Shopify storefront's Algolia
  # search index (`shopify_products`) — the index the relaton gem's BSI
  # flavor queries through Relaton::Bsi::HitCollection. The search-only
  # key cannot call `browse`, the key paginates at most one page per
  # query (`paginationLimitedTo`), but every record carries a numeric
  # Shopify `id`: the whole index is walked with a
  # `numericFilters: ["id > cursor"]` cursor, taking the batch's largest
  # id as the next one, until a batch comes back short.
  module Catalog
    HOST = "575YE157G9-dsn.algolia.net".freeze
    INDEX = "shopify_products".freeze
    APP_ID = "575YE157G9".freeze
    # The storefront's public client search key (the same pair
    # Relaton::Bsi::HitCollection ships; search-only by design).
    API_KEY = "a057b4e74099445df2eddb7940828a10".freeze
    PAGE_SIZE = 1000
    # Sequential queries only; the pause keeps the walk a polite client
    # of the search CDN (it also throttles bursts of concurrent walks).
    WALK_DELAY = 0.3
    # Records come back fat (highlight/snippet payloads); only the
    # mapping's fields are retrieved.
    ATTRIBUTES = [
      "objectID", "id", "handle", "title", "product_type", "updated_at",
      "meta",
    ].freeze

    module_function

    # @return [Array<Hash>] every catalogue record, one page per Algolia
    #   query, ordered by the walk (not sorted; callers key by objectID)
    def hits(delay: WALK_DELAY)
      records = []
      seen = Set.new
      cursor = 0
      loop do
        batch = page(cursor)
        fresh = batch.reject { |h| seen.include?(h["objectID"]) }
        warn "catalog: cursor #{cursor} batch #{batch.size} (#{fresh.size} new)" if ENV["DEBUG"]
        records.concat(fresh)
        seen.merge(fresh.map { |h| h["objectID"] })
        top = fresh.filter_map { |h| h["id"] }.max
        break if fresh.size < PAGE_SIZE || top.nil? || top <= cursor

        cursor = top
        sleep delay
      end
      warn "catalog: walked #{records.size} records" unless records.empty?
      records
    end

    # One cursor page. Retried through Json with the crawler's backoff.
    #
    # @param cursor [Integer] exclusive lower bound on the record `id`
    # @return [Array<Hash>]
    def page(cursor)
      body = {
        hitsPerPage: PAGE_SIZE,
        numericFilters: ["id > #{cursor}"],
        attributesToRetrieve: ATTRIBUTES,
      }
      Json.post_json("https://#{HOST}/1/indexes/#{INDEX}/query", body)
         .fetch("hits", [])
    end
  end
end
