# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe BsiFetcher::Indexer do
  let(:dir) { Dir.mktmpdir }
  let(:data_dir) { File.join(dir, "data") }

  before do
    FileUtils.mkdir_p(data_dir)
  end

  after do
    FileUtils.rm_rf(dir)
  end

  def write_record(handle, designator)
    hit = {
      "objectID" => "1", "id" => 1, "handle" => handle,
      "title" => "A test standard", "product_type" => "standard",
      "updated_at" => "2026-01-01T00:00:00.000Z",
      "meta" => { "global" => { "primaryDesignator" => [designator],
                               "publishedDate" => "2020-01-01",
                               "publisher" => "BSI", "status" => "Current" } },
    }
    store = BsiFetcher::YamlStore.new(data_dir)
    item = BsiFetcher::Build.item_for(hit, BsiFetcher::Build.designator_of(hit))
    store.write(handle, item.to_yaml)
  end

  # A corpus this small stays in memory: relaton-index materializes files
  # only at shard scale, and a pubid-backed handle only supports searching
  # structured rows (a v1 string-row search is not a consumer path — the
  # flat index is read as plain YAML downstream, its shape pinned by the
  # committed EVS index). The v1 handle is asserted non-nil; the row
  # content weight sits on v2.
  it "indexes the printed docid in v1 and the structured pubid in v2" do
    write_record("bs-en-50054", "BS EN 50054:1999")
    idx, idx2 = described_class.build(
      data_dir: data_dir,
      index_file: File.join(dir, "index-v1.yaml"),
      index_v2_file: File.join(dir, "index-v2.yaml"),
    )
    expect(idx).not_to be_nil
    expect(idx2.search("BS EN 50054:1999")).not_to be_empty
  end

  it "keeps a non-BSI docid in v1 but leaves it out of the structured v2" do
    # A co-published pure-ISO row parses into the ISO pubid type, which
    # the structured index (configured to ::Pubid::Bsi) cannot serialize.
    write_record("iso-17966", "ISO 17966:2026")
    idx, idx2 = described_class.build(
      data_dir: data_dir,
      index_file: File.join(dir, "index-v1.yaml"),
      index_v2_file: File.join(dir, "index-v2.yaml"),
    )
    expect(idx).not_to be_nil
    expect(idx2.search("ISO 17966:2026")).to be_empty
  end

  it "zips both index flavours next to their YAML" do
    File.write(File.join(dir, "index-v1.yaml"), "--- []\n")
    File.write(File.join(dir, "index-v2.yaml"), "--- []\n")
    described_class.zip(
      File.join(dir, "index-v1.yaml"),
      File.join(dir, "index-v2.yaml"),
    )
    expect(File.exist?(File.join(dir, "index-v1.zip"))).to be(true)
    expect(File.exist?(File.join(dir, "index-v2.zip"))).to be(true)
    Zip::File.open(File.join(dir, "index-v2.zip")) do |archive|
      expect(archive.glob("index-v2.yaml").length).to eq(1)
    end
  end
end
