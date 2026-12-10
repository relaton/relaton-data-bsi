# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe BsiFetcher::Catalog do
  let(:endpoint) { "https://#{described_class::HOST}/1/indexes/#{described_class::INDEX}/query" }
  let(:page1) { JSON.parse(File.read(File.expand_path("../fixtures/algolia_page1.json", __dir__))) }
  let(:page2) { JSON.parse(File.read(File.expand_path("../fixtures/algolia_page2.json", __dir__))) }

  # Fixture id spans: page1 = 998 fillers at 4.0e12..4.0e12+997 plus the
  # two named hits at 6.91e12; page2's hit at 7.0e12. The hi-bound probe
  # answers empty above 10^13, so the walk covers (0, 10^13]: the parent
  # range answers full (page1), and its MEDIAN id (computed from the
  # fixture below) splits the children — the left leaf answers the low
  # fillers only, the right leaf everything above the median.
  def stub_walk
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: 1, numericFilters: ["id > 1000000000000"] }))
      .to_return(body: '{"hits":[{"id":4000000000000}]}')
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: 1, numericFilters: ["id > 10000000000000"] }))
      .to_return(body: '{"hits":[]}')
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: described_class::PAGE_SIZE,
                                  numericFilters: ["id > 0", "id <= 10000000000000"] }))
      .to_return(body: page1_body)
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: described_class::PAGE_SIZE,
                                  numericFilters: ["id > 0", "id <= #{walk_median}"] }))
      .to_return(body: page1_low_body)
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: described_class::PAGE_SIZE,
                                  numericFilters: ["id > #{walk_median}", "id <= 10000000000000"] }))
      .to_return(body: page1_high_and_page2_body)
  end

  # The median id the walk derives from its full parent page.
  def walk_median
    @walk_median ||= page1["hits"].map { |h| h["id"] }.sort[page1["hits"].size / 2]
  end

  def page1_low_body
    @page1_low_body ||= JSON.generate(
      "hits" => page1["hits"].select { |h| h["id"] <= walk_median }
    )
  end

  def page1_high_and_page2_body
    @page1_high_and_page2_body ||= JSON.generate(
      "hits" => page1["hits"].select { |h| h["id"] > walk_median } + page2["hits"]
    )
  end

  def page1_named_body
    @page1_named_body ||= JSON.generate("hits" => page1["hits"].first(2))
  end

  def page1_body
    @page1_body ||= File.read(File.expand_path("../fixtures/algolia_page1.json", __dir__))
  end

  def page2_body
    @page2_body ||= File.read(File.expand_path("../fixtures/algolia_page2.json", __dir__))
  end

  it "proves the upper bound by an empty probe, then walks ranges, splitting full pages" do
    stub_walk
    hits = described_class.hits(delay: 0)
    # The parent range was full, so it split: the left leaf carries page1's
    # named hits, the right leaf page2's — every record exactly once.
    expect(hits.length).to eq(1001)
    expect(hits.first(2).map { |h| h["objectID"] }).to eq(
      ["40367128346789", "40360677540005"]
    )
    expect(hits.last["objectID"]).to eq("40360000000001")
  end

  it "sends the search key and trims retrieved attributes" do
    stub_walk
    described_class.hits(delay: 0)
    expect(WebMock).to have_requested(:post, endpoint).at_least_once.with { |req|
      req.headers["X-Algolia-Application-Id"] == described_class::APP_ID &&
        req.headers["X-Algolia-Api-Key"] == described_class::API_KEY &&
        req.body.include?("attributesToRetrieve")
    }
  end

  it "drops a range that is full at minimum width, loudly" do
    # A single-id range over PAGE_SIZE records cannot recurse (the split
    # midpoint would not move); the walk warns and keeps going rather
    # than loop forever. Driven at the leaf directly: a minimum-width
    # range answering a full page.
    body = {
      "hits" => Array.new(described_class::PAGE_SIZE) do |i|
        {"objectID" => "dup-#{i}", "id" => 6911772983461, "handle" => "dup-#{i}",
         "title" => "t", "product_type" => "standard",
         "updated_at" => "2026-01-01T00:00:00.000Z",
         "meta" => {"global" => {"primaryDesignator" => ["BS 1:2020"]}}}
      end,
    }
    stub_request(:post, endpoint)
      .with(body: hash_including({ numericFilters: ["id > 6911772983460", "id <= 6911772983461"] }))
      .to_return(body: JSON.generate(body))
    records = []
    expect { described_class.walk(records, Set.new, 6911772983460, 6911772983461, 0) }
      .to output(/full and unsplittable at median/).to_stderr
    expect(records.length).to eq(described_class::PAGE_SIZE)
  end

  it "retries a failed query and moves on" do
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: 1, numericFilters: ["id > 1000000000000"] }))
      .to_return(body: '{"hits":[{"id":4000000000000}]}')
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: 1, numericFilters: ["id > 10000000000000"] }))
      .to_return(body: '{"hits":[]}')
    stub_request(:post, endpoint)
      .with(body: hash_including({ numericFilters: ["id > 0", "id <= 10000000000000"] }))
      .to_return({ status: 502 }, { body: page1_body })
    stub_request(:post, endpoint)
      .with(body: hash_including({ numericFilters: ["id > 0", "id <= #{walk_median}"] }))
      .to_return(body: page1_low_body)
    stub_request(:post, endpoint)
      .with(body: hash_including({ numericFilters: ["id > #{walk_median}", "id <= 10000000000000"] }))
      .to_return(body: page1_high_and_page2_body)

    # two delays = one retry granted
    stub_const("BsiFetcher::Json::RETRY_DELAYS", [0, 0])
    hits = described_class.hits(delay: 0)
    expect(hits.length).to eq(page1["hits"].length + page2["hits"].length)
  end
end
