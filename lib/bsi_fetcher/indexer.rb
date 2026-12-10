# frozen_string_literal: true

require "relaton/index"
require "relaton/bsi"
require "zip"

module BsiFetcher
  # Builds the docid → file-path index over data/*.yaml using
  # relaton-index, and compresses each index YAML into a sibling
  # index*.zip (the layout the released consumers expect). Mirrors the
  # EVS fetcher's Indexer; no type-specific logic.
  #
  # Two index flavours, built in a single pass:
  #   * index-v1.yaml  — flat string docid → file
  #   * index-v2.yaml  — structured Pubid::Bsi identifier → file
  module Indexer
    module_function

    def build(data_dir:, index_file:, index_v2_file: nil)
      idx = Relaton::Index.find_or_create(
        :bsi, file: File.basename(index_file), pubid_class: ::Pubid::Bsi::Identifier
      )
      idx2 = index_v2_file && Relaton::Index.find_or_create(
        :bsi, file: File.basename(index_v2_file), pubid_class: ::Pubid::Bsi::Identifier
      )
      base = File.dirname(File.expand_path(index_file))

      Dir[File.join(data_dir, "*.yaml")].sort.each do |f|
        item = Relaton::Bsi::Item.from_yaml(File.read(f, encoding: "UTF-8"))
        docid = item.docidentifier.find(&:primary) || item.docidentifier.first
        unless docid
          warn "Error processing #{f}: no docidentifier"
          next
        end
        rel = File.expand_path(f).delete_prefix("#{base}/")
        # BSI's Docidentifier stores the parsed Pubid instance in content
        # (the Iso::Type::Pubid lutaml type); the index needs the printed
        # form.
        idx.add_or_update docid.content.to_s, rel
        # The printed form off the catalogue — the primary docidentifier.
        add_pubid(idx2, docid.content, rel) if idx2
      rescue StandardError => e
        warn "Error processing #{f}: #{e.message}"
      end

      idx.save
      idx2&.save
      [idx, idx2]
    end

    # An unparseable printed id is warned about and left out of index-v2,
    # not fatal. A printed id that parses into ANOTHER flavor's pubid type
    # (the catalogue's co-published rows parse as pure ISO/CEN
    # identifiers) is skipped the same way: the structured index carries
    # ::Pubid::Bsi identifiers only — the configured pubid_class is the
    # only shape relaton-index serializes — while index-v1 keeps the row
    # by its printed string, and the ISO/CEN canonical records live in
    # their own flavors' datasets.
    def add_pubid(idx, id, rel)
      pubid = ::Pubid::Bsi::Identifier.parse(id.to_s)
      unless pubid.is_a?(::Pubid::Bsi::Identifier)
        warn "skipping non-BSI identifier #{id.inspect} in index-v2"
        return
      end
      idx.add_or_update pubid, rel
    rescue Pubid::Errors::Error => e
      warn "Error indexing #{id}: #{e.message}"
    end

    def zip(*index_files)
      index_files.compact.each do |yaml|
        zip_path = "#{yaml.chomp('.yaml')}.zip"
        File.delete(zip_path) if File.exist?(zip_path)
        Zip::File.open(zip_path, create: true) do |archive|
          archive.add(File.basename(yaml), yaml)
        end
      end
    end
  end
end
