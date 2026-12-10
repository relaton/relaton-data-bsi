# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe BsiFetcher::Build do
  let(:page1) { JSON.parse(File.read(File.expand_path("../fixtures/algolia_page1.json", __dir__))) }

  describe ".run" do
    it "writes one record per catalogue hit and returns the count" do
      Dir.mktmpdir do |dir|
        store = BsiFetcher::YamlStore.new(dir)
        written = described_class.run(store: store, hits: page1["hits"])
        expect(written).to eq(page1["hits"].length)
        expect(store.exist?("electrical-apparatus-for-the-detection-and-measurement-of-combustible-gases")).to be(true)
        expect(store.exist?("pas-24-2016-enhanced-security-performance-requirements")).to be(true)
      end
    end

    it "skips a hit whose designator is absent and a non-standard with an unparseable one" do
      ad_kit = {
        "objectID" => "1", "id" => 5, "handle" => "marketing-kit",
        "title" => "BSI marketing kit", "product_type" => "marketing-kit",
        "updated_at" => "2026-01-01T00:00:00.000Z",
        "meta" => { "global" => {} },
      }
      book = {
        "objectID" => "2", "id" => 6, "handle" => "a-handbook",
        "title" => "A handbook", "product_type" => "publication",
        "updated_at" => "2026-01-01T00:00:00.000Z",
        "meta" => { "global" => { "primaryDesignator" => ["A handbook of standards"],
                                 "publisher" => "BSI", "status" => "Current" } },
      }
      Dir.mktmpdir do |dir|
        store = BsiFetcher::YamlStore.new(dir)
        written = described_class.run(store: store, hits: [ad_kit, book])
        expect(written).to be_zero
        expect(store.exist?("marketing-kit")).to be(false)
        expect(store.exist?("a-handbook")).to be(false)
      end
    end

    it "keeps a standard row whose designator pubid cannot parse" do
      odd = {
        "objectID" => "3", "id" => 7, "handle" => "bs-381c-set",
        "title" => "Colour co-ordinated build components set",
        "product_type" => "standard",
        "updated_at" => "2026-01-01T00:00:00.000Z",
        "meta" => { "global" => { "primaryDesignator" => ["BS 381C SET:1996 (R2002)"],
                                 "publishedDate" => "1996-01-01",
                                 "publisher" => "BSI", "status" => "Withdrawn" } },
      }
      Dir.mktmpdir do |dir|
        store = BsiFetcher::YamlStore.new(dir)
        written = described_class.run(store: store, hits: [odd])
        expect(written).to eq(1)
        record = store.read("bs-381c-set")
        expect(record["docidentifier"][0]["content"]).to eq("BS 381C SET:1996 (R2002)")
      end
    end

    it "skips a record whose fetched date already covers the catalogue updated_at" do
      hit = page1["hits"].first
      Dir.mktmpdir do |dir|
        store = BsiFetcher::YamlStore.new(dir)
        described_class.run(store: store, hits: [hit])
        # Backdate the stored fetched date so the hit counts as fresh, then
        # rerun with force unset: nothing is rewritten.
        yaml = store.read(hit["handle"])
        yaml["fetched"] = "2030-01-01"
        File.write(store.path_for(hit["handle"]), YAML.dump(yaml))
        written = described_class.run(store: store, hits: [hit])
        expect(written).to be_zero
      end
    end
  end

  describe ".item_for" do
    subject(:item) { described_class.item_for(hit, BsiFetcher::Build.designator_of(hit)) }

    let(:hit) { page1["hits"].first }

    it "carries the primary BSI docidentifier" do
      expect(item.docidentifier.length).to eq(1)
      docid = item.docidentifier.first
      expect(docid.type).to eq("BSI")
      expect(docid.content).to eq("BS EN 50054:1999")
      expect(docid.primary).to be(true)
    end

    it "splits the catalogue title into intro/main and keeps the whole as main" do
      types = item.title.map(&:type)
      expect(types).to eq(%w[title-intro title-main main])
      expect(item.title.first.content).to eq(
        "Electrical apparatus for the detection and measurement of combustible gases"
      )
      expect(item.title.last.content).to eq(
        "Electrical apparatus for the detection and measurement of combustible gases - General requirements and test methods"
      )
    end

    it "maps the published date, status and publisher" do
      expect(item.date.first.type).to eq("published")
      expect(item.date.first.from.to_s).to eq("1999-06-15")
      expect(item.status.stage.content).to eq("Withdrawn")
      pub = item.contributor.first
      expect(pub.role.first.type).to eq("publisher")
      expect(pub.organization.name.first.content).to eq("British Standards Institution")
    end

    it "maps ICS, doctype and the structured identifier in ext" do
      expect(item.ext.ics.first.code).to eq("13.220.50")
      expect(item.ext.ics.first.text).to eq("Fire-resistance of building materials and elements")
      expect(item.ext.doctype.content).to eq("standard")
      expect(item.ext.flavor).to eq("bsi")
      pn = item.ext.structuredidentifier.first.project_number
      expect(pn.content).to eq("BS EN 50054")
      expect(pn.origyr).to eq("1999")
    end

    it "overrides the doctype for PAS rows" do
      pas = page1["hits"][1]
      item = described_class.item_for(pas, BsiFetcher::Build.designator_of(pas))
      expect(item.ext.doctype.content).to eq("publicly-available-specification")
    end

    it "links the record to its catalogue page" do
      expect(item.source.first.type).to eq("src")
      expect(item.source.first.content).to eq(
        "https://shop.bsigroup.com/products/electrical-apparatus-for-the-detection-and-measurement-of-combustible-gases"
      )
    end

    it "computes the record id from the docidentifier" do
      expect(item.id).to eq("BSEN500541999")
    end
  end
end
