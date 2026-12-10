#!/usr/bin/env ruby
# frozen_string_literal: true

# Crawler entry point (the relaton/support workflow runs `bundle exec ruby
# crawler.rb`, then commits the index*.yaml / index*.zip it produces).
#
# Walks the Algolia catalogue into data/ first, then indexes what was
# written.
#
#   --force        re-map every hit, not only the ones whose catalogue
#                  updated_at is newer than their record's fetched date
#   --limit N      map at most N records this run (a partial walk; the
#                  index still covers everything on disk)
#   --reindex      skip the walk, rebuild the indexes over data/

require "bundler/setup"
require "optparse"
$LOAD_PATH.unshift File.expand_path("lib", __dir__)
require "bsi_fetcher"

INDEX_V1 = "index-v1.yaml"
INDEX_V2 = "index-v2.yaml"

options = { force: false, limit: nil, reindex: false }
OptionParser.new do |o|
  o.on("--force") { options[:force] = true }
  o.on("--limit N", Integer) { |n| options[:limit] = n }
  o.on("--reindex") { options[:reindex] = true }
end.parse!(ARGV)

unless options[:reindex]
  hits = BsiFetcher::Catalog.hits
  hits = hits.first(options[:limit]) if options[:limit]
  store = BsiFetcher::YamlStore.new("data")
  written = BsiFetcher::Build.run(store: store, hits: hits, force: options[:force])
  warn "mapped #{written} of #{hits.length} catalogue records" unless written.zero?
end

BsiFetcher::Indexer.build(
  data_dir: "data",
  index_file: INDEX_V1,
  index_v2_file: INDEX_V2,
)
BsiFetcher::Indexer.zip(INDEX_V1, INDEX_V2)
