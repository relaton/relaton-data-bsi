# frozen_string_literal: true

# BsiFetcher builds the BSI catalogue (knowledge.bsigroup.com) into
# data/*.yaml Relaton records and builds the two index flavours over them.
#
#   * Catalog — the BSI Shopify storefront's Algolia search index
#     (`shopify_products`), the same index the relaton gem's BSI flavor
#     searches for Relaton::Bsi::Bibliography.get. The search-only API key
#     cannot `browse`, and the index caps pagination at a single page, but
#     every record carries a numeric Shopify `id`: the catalogue is walked
#     with a `numericFilters: ["id > cursor"]` cursor, ~188 pages of 1000
#     for ~188k records. This is the one complete, machine-readable
#     inventory of the catalogue — the knowledge site's sitemap lists URLs
#     whose pubids only survive into the page payloads.
#   * Build — maps each hit onto Relaton::Bsi::ItemData with the flavor's
#     own model classes, mirroring the field mapping of
#     Relaton::Bsi::Scraper (the live flavor's per-item GraphQL client)
#     minus the GraphQL-only enrichment fields (abstract, committee,
#     ISBN): the catalogue walk must not cost one Shopify request per
#     product. A hit whose designator pubid cannot parse stays in the
#     corpus when the product row is a standard — the grammar's gaps are
#     reported, not a reason to drop real standards — and marketing kits
#     are dropped outright.
#   * Indexer — index-v1 (string docid) and index-v2 (structured
#     Pubid::Bsi) in one pass over data/*.yaml, each zipped.

require "bsi_fetcher/catalog"
require "bsi_fetcher/http"
require "bsi_fetcher/yaml_store"
require "bsi_fetcher/build"
require "bsi_fetcher/indexer"
