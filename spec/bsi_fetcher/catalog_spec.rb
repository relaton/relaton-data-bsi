# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe BsiFetcher::Catalog do
  let(:endpoint) { "https://#{described_class::HOST}/1/indexes/#{described_class::INDEX}/query" }

  # A full page walks to the short one; the short page ends the walk.
  def stub_pages
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: described_class::PAGE_SIZE,
                                  numericFilters: ["id > 0"] }))
      .to_return(body: File.read(File.expand_path("../fixtures/algolia_page1.json", __dir__)))
    stub_request(:post, endpoint)
      .with(body: hash_including({ hitsPerPage: described_class::PAGE_SIZE,
                                  numericFilters: ["id > 6911772983461"] }))
      .to_return(body: File.read(File.expand_path("../fixtures/algolia_page2.json", __dir__)))
  end

  it "walks pages by the largest id until a batch comes back short" do
    stub_pages
    hits = described_class.hits(delay: 0)
    expect(hits.length).to eq(1001)
    expect(hits.first(2).map { |h| h["objectID"] }).to eq(
      ["40367128346789", "40360677540005"]
    )
    expect(hits.last["objectID"]).to eq("40360000000001")
  end

  it "sends the search key and trims retrieved attributes" do
    stub_pages
    described_class.hits(delay: 0)
    expect(WebMock).to have_requested(:post, endpoint).twice.with { |req|
      req.headers["X-Algolia-Application-Id"] == described_class::APP_ID &&
        req.headers["X-Algolia-Api-Key"] == described_class::API_KEY &&
        req.body.include?("attributesToRetrieve")
    }
  end

  it "stops on a cursor that did not advance" do
    # Every batch answers with the same page: the second adds nothing, so
    # its top id does not pass the cursor and the walk ends without an
    # infinite loop.
    body = File.read(File.expand_path("../fixtures/algolia_page1.json", __dir__))
    stub_request(:post, endpoint).to_return(body: body)
    hits = described_class.hits(delay: 0)
    expect(hits.length).to eq(1000)
    expect(hits.first["objectID"]).to eq("40367128346789")
  end

  it "retries a failed query and moves on" do
    stub_request(:post, endpoint)
      .with(body: hash_including({ numericFilters: ["id > 0"] }))
      .to_return({ status: 502 },
                 { body: File.read(File.expand_path("../fixtures/algolia_page1.json", __dir__)) })
    stub_request(:post, endpoint)
      .with(body: hash_including({ numericFilters: ["id > 6911772983461"] }))
      .to_return(body: File.read(File.expand_path("../fixtures/algolia_page2.json", __dir__)))

    # two delays = one retry granted
    stub_const("BsiFetcher::Json::RETRY_DELAYS", [0, 0])
    hits = described_class.hits(delay: 0)
    expect(hits.length).to eq(1001)
  end
end
