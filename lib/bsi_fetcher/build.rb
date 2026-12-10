# frozen_string_literal: true

require "date"
require "relaton/bsi"

module BsiFetcher
  # Maps Algolia catalogue hits onto Relaton::Bsi::ItemData records, one
  # file per hit handle. The field mapping mirrors Relaton::Bsi::Scraper
  # — the live flavor's item builder — for every field the Algolia
  # catalogue carries: docidentifier, titles (intro/main/part split),
  # published date, status, publisher, ICS, doctype, structured
  # identifier, source link, London place. The Scraper's GraphQL-only
  # enrichment (abstract, committee contributor, ISBN docid) has no
  # catalogue counterpart and is absent here; the catalogue walk costs no
  # Shopify request per product.
  module Build
    DEFAULT_DELAY = 0.0
    MAX_RECORDS_PER_RUN = Integer(ENV.fetch("BSI_MAX_RECORDS", "0"), 10)

    # Product rows whose product_type is one of these stay in the corpus
    # even when their designator defeats the pubid grammar (e.g. the
    # catalogue's `BS 381C SET:1996 (R2002)` codes): a standard without a
    # parseable id is a grammar gap to report, not a record to drop.
    # Anything else without a parseable designator (publications,
    # marketing kits) is not a standard and does not belong in the corpus.
    STANDARD_TYPES = %w[standard fast-track-standard].freeze
    # The BSI organization record shared by every record's publisher and
    # copyright owner (the Scraper's bsi_org).
    BSI_ORG = lambda do
      abbre = Relaton::Bib::LocalizedString.new(content: "BSI", language: "en", script: "Latn")
      name = Relaton::Bib::TypedLocalizedString.new(
        content: "British Standards Institution", language: "en", script: "Latn"
      )
      uri = Relaton::Bib::Uri.new(content: "https://www.bsigroup.com/")
      Relaton::Bib::Organization.new(abbreviation: abbre, name: [name], uri: [uri])
    end.call

    module_function

    # @param store [YamlStore]
    # @param hits [Array<Hash>] Catalog records
    # @param delay [Float] kept for parity with the EVS fetcher's pacing
    #   knob; the Algolia walk needs none
    # @param force [Boolean] rewrite records already on disk
    # @return [Integer] the number of files written
    def run(store:, hits:, delay: DEFAULT_DELAY, force: false)
      written = 0
      hits.each do |hit|
        designator = designator_of(hit)
        if designator.nil? || designator.empty?
          warn "skipping #{hit['handle']}: no designator"
          next
        end
        unless !force && fresh?(store, hit["handle"], hit["updated_at"])
          item = item_for(hit, designator)
          if item
            store.write(hit["handle"], item.to_yaml)
            written += 1
          end
        end
        break if MAX_RECORDS_PER_RUN.positive? && written >= MAX_RECORDS_PER_RUN

        sleep delay if delay.positive?
      rescue StandardError => e
        warn "failed #{hit['handle']}: #{e.class}: #{e.message}"
      end
      written
    end

    # The catalogue's designator for a record: the Scraper reads
    # `meta.global.primaryDesignator`, a per-variant list whose first
    # entry the flavor's HitCollection takes. HitCollection also strips
    # the catalogue's non-identifier suffixes (LOOSELEAF, A5 LAMINATED,
    # the TC marker) off the code it parses; the same cleanup runs here,
    # or every technical-change row would defeat the grammar.
    def designator_of(hit)
      code = Array(hit.dig("meta", "global", "primaryDesignator")).first
      code&.sub(/\s?(?:LOOSELEAF|\(A5 LAMINATED\)|-\s?TC$)/, "")
    end

    # A record whose stored `fetched:` date is on or after the hit's
    # catalogue `updated_at` is skipped, so a crawl resumes and the daily
    # run re-fetches only what changed upstream.
    def fresh?(store, handle, updated_at)
      fetched = store.fetched_on(handle)
      updated = Date.iso8601(updated_at.to_s) rescue nil
      fetched && updated && fetched >= updated
    end

    # @return [Relaton::Bsi::ItemData, nil] nil when the hit is not a
    #   standard the corpus keeps
    def item_for(hit, designator)
      parsed = parse(designator, hit["handle"])
      if parsed.nil? && !STANDARD_TYPES.include?(hit["product_type"])
        warn "skipping #{hit['handle']}: unparseable designator #{designator.inspect}, product_type #{hit['product_type'].inspect}"
        return nil
      end
      warn "keeping #{hit['handle']}: unparseable designator #{designator.inspect}, standard row" if parsed.nil?

      build_item(hit, designator)
    end

    def parse(designator, handle)
      Relaton::Bsi::Bibliography.parse(designator)
    rescue Pubid::Errors::Error, TypeError => e
      warn "unparseable #{designator.inspect} (#{handle}): #{e.message}" if ENV["DEBUG"]
      nil
    end

    # The Scraper's mapping, hit-only. Mirrors Scraper.parse_page minus
    # the GraphQL data argument: no abstract, no committee contributor,
    # no ISBN docid.
    def build_item(hit, designator) # rubocop:disable Metrics/MethodLength
      item = Relaton::Bsi::ItemData.new(
        fetched: Date.today.to_s,
        type: "standard",
        docidentifier: [Relaton::Bsi::Docidentifier.new(type: "BSI", content: designator, primary: true)],
        docnumber: designator.match(/\d+/).to_s,
        language: ["en"],
        script: ["Latn"],
        title: fetch_titles(hit["title"]),
        status: fetch_status(hit.dig("meta", "global", "status")),
        date: fetch_dates(hit),
        contributor: [contributor_publisher(hit)],
        copyright: fetch_copyright(hit),
        source: [Relaton::Bib::Uri.new(
          type: "src", content: "#{Relaton::Bsi::HitCollection::DOMAIN}/products/#{hit['handle']}"
        )],
        place: [Relaton::Bib::Place.new(city: "London")],
        ext: fetch_ext(hit, designator),
      )
      item.create_id
      item
    end

    # Scraper#fetch_titles: the catalogue title splits on " - "/" — " into
    # intro/main/part, and the whole string is kept as the main title.
    def fetch_titles(title)
      titles = split_title(title).map do |t|
        Relaton::Bib::Title.new(**t, language: "en", script: "Latn")
      end
      titles << Relaton::Bib::Title.new(type: "main", content: title, language: "en", script: "Latn")
    end

    def split_title(title)
      ttls = title.split(/\s(?:-|—)\s/)
      case ttls.size
      when 0, 1 then [{ type: "title-main", content: ttls.first }]
      else intro_or_part(ttls)
      end
    end

    def intro_or_part(ttls)
      titles = [{ type: "title-intro", content: ttls[0] }, { type: "title-main", content: ttls[1] }]
      parts = ttls.slice(2..)
      titles << { type: "title-part", content: parts.join(" -- ") } if parts&.any?
      titles
    end

    def fetch_status(status)
      return unless status

      stage = Relaton::Bib::Status::Stage.new(content: status)
      Relaton::Bib::Status.new(stage: stage)
    end

    def fetch_dates(hit)
      published = hit.dig("meta", "global", "publishedDate")
      published ? [Relaton::Bib::Date.new(type: "published", from: published)] : []
    end

    # Scraper#fetch_contributors with no GraphQL committee: the publisher
    # alone. The publisher is the hit's own (BSI, or an adopted-from
    # publisher such as ASTM/ISO on the catalogue's co-published rows).
    def contributor_publisher(hit)
      role = Relaton::Bib::Contributor::Role.new(type: "publisher")
      Relaton::Bib::Contributor.new(role: [role], organization: owner_entity(hit))
    end

    def fetch_copyright(hit)
      owner = Relaton::Bib::ContributionInfo.new(organization: owner_entity(hit))
      date = hit.dig("meta", "global", "publishedDate")
      from = date ? Date.parse(date).year.to_s : Date.today.year.to_s
      [Relaton::Bib::Copyright.new(owner: [owner], from: from)]
    end

    def owner_entity(hit)
      publisher = hit.dig("meta", "global", "publisher")
      case publisher
      when "BSI", nil, "" then BSI_ORG
      else
        name = Relaton::Bib::TypedLocalizedString.new(content: publisher)
        Relaton::Bib::Organization.new(name: [name])
      end
    end

    def fetch_ext(hit, designator)
      Relaton::Bsi::Ext.new(
        doctype: Relaton::Bsi::Doctype.new(content: doctype(hit)),
        flavor: "bsi",
        ics: fetch_ics(hit.dig("meta", "global", "icsCodesAlgoliaStringArray") || []),
        structuredidentifier: fetch_structuredid(designator),
      )
    end

    # Scraper#doctype's special cases ride the designator, the product
    # row's own type otherwise.
    def doctype(hit)
      code = designator_of(hit).to_s
      case code
      when /(^|\s)Flex\s/ then "flex-standard"
      when /(^|\s)PAS\s/ then "publicly-available-specification"
      else hit["product_type"]
      end
    end

    # The catalogue's ICS strings are "code description" pairs; the
    # Scraper's Isoics.fetch would re-resolve the description per code.
    def fetch_ics(ics)
      ics.map do |s|
        code, text = s.to_s.split(" ", 2)
        Relaton::Bib::ICS.new(code: code, text: text)
      end
    end

    def fetch_structuredid(designator)
      content, origyr = designator.split(":")
      project_number = Relaton::Iso::ProjectNumber.new(content: content, origyr: origyr)
      Relaton::Iso::StructuredIdentifier.new(project_number: project_number)
    end
  end
end
