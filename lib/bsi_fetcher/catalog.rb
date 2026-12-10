# frozen_string_literal: true

require "json"
require "net/http"
require "set"
require "uri"

require "bsi_fetcher/http"

module BsiFetcher
  # Enumerates the BSI catalogue from the Shopify storefront's Algolia
  # search index (`shopify_products`) — the index the relaton gem's BSI
  # flavor queries through Relaton::Bsi::HitCollection. The search-only
  # key cannot call `browse`, and the key paginates at most one page per
  # query (`paginationLimitedTo`), so the index is walked by id-range
  # partitioning: every record carries a numeric Shopify `id`; a range
  # whose query returns a full page has more than PAGE_SIZE records and
  # splits at its midpoint, recursively, until every leaf range fits one
  # page. A plain "id > cursor" walk does not work: Algolia answers in
  # its own ranking order, so a page's largest id is not the catalogue's
  # next cursor.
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
    # The exclusive upper bound of the walk, proven beyond the largest
    # `id` in the index by an exponential probe before the walk starts.
    HI_PROBE_START = 10**12
    HI_PROBE_LIMIT = 10**16
    # Records come back fat (highlight/snippet payloads); only the
    # mapping's fields are retrieved.
    ATTRIBUTES = [
      "objectID", "id", "handle", "title", "product_type", "updated_at",
      "meta",
    ].freeze

    module_function

    # @return [Array<Hash>] every catalogue record, the ranges walked in
    #   id order (record order within a range is Algolia's)
    def hits(delay: WALK_DELAY)
      records = []
      seen = Set.new
      walk(records, seen, 0, hi_bound, delay)
      warn "catalog: walked #{records.size} records" unless records.empty?
      records
    end

    # The walk's exclusive upper bound: the smallest power of ten past
    # every `id` in the index, proven by an empty filtered count.
    def hi_bound
      hi = HI_PROBE_START
      hi *= 10 while hi <= HI_PROBE_LIMIT && any_above?(hi)
      hi
    end

    # Records with `id` above `lo`, up to `hi`. A full page recurses;
    # anything shorter is a complete leaf. The split pivots on the MEDIAN
    # id of the returned page, not the range's numeric midpoint: ids
    # cluster hard (Shopify allocates in bursts), and a width split would
    # re-walk the same narrow band dozens of levels deep. A median split
    # bounds the recursion by the record population — log2 of the records
    # above PAGE_SIZE, not of the number line.
    def walk(records, seen, lo, hi, delay)
      batch = page(lo, hi)
      fresh = batch.reject { |h| seen.include?(h["objectID"]) }
      warn "catalog: range (#{lo}, #{hi}] batch #{batch.size} (#{fresh.size} new)" if ENV["DEBUG"]
      records.concat(fresh)
      seen.merge(fresh.map { |h| h["objectID"] })
      return if batch.size < PAGE_SIZE

      mid = batch.map { |h| h["id"] }.sort[batch.size / 2]
      if mid.nil? || mid <= lo || mid >= hi
        # ids are near-unique; a still-full range the median cannot split
        # means over PAGE_SIZE variants sharing one id. Loudly dropped
        # rather than silently truncated.
        warn "catalog: range (#{lo}, #{hi}] full and unsplittable at median; #{batch.size} records dropped"
        return
      end
      walk(records, seen, lo, mid, delay)
      walk(records, seen, mid, hi, delay)
    end

    # Whether any record has `id` above `lo`.
    def any_above?(lo)
      page(lo, nil, hits_per_page: 1).any?
    end

    # One range page. Retried through Json with the crawler's backoff.
    #
    # @param lo [Integer] exclusive lower bound on the record `id`
    # @param hi [Integer, nil] exclusive upper bound, or nil for open
    # @return [Array<Hash>]
    def page(lo, hi, hits_per_page: PAGE_SIZE)
      filters = ["id > #{lo}"]
      filters << "id <= #{hi}" if hi
      body = {
        hitsPerPage: hits_per_page,
        numericFilters: filters,
        attributesToRetrieve: ATTRIBUTES,
      }
      Json.post_json("https://#{HOST}/1/indexes/#{INDEX}/query", body)
         .fetch("hits", [])
    end
  end
end
