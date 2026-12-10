# frozen_string_literal: true

require "fileutils"

module BsiFetcher
  # Single place that owns YAML I/O for the data/ directory: encoding,
  # location resolution, the idempotency policy, and the `fetched:` date a
  # resumable crawl reads to decide whether a record changed upstream.
  class YamlStore
    def initialize(dir)
      @dir = File.expand_path(dir)
      FileUtils.mkdir_p(@dir)
    end

    def write(name, yaml, overwrite: true)
      path = path_for(name)
      return false if File.exist?(path) && !overwrite

      File.write(path, yaml, encoding: "UTF-8")
      true
    end

    # @return [Hash, nil] the record, or nil when absent or unreadable
    def read(name)
      path = path_for(name)
      return unless File.exist?(path)

      YAML.safe_load(File.read(path, encoding: "UTF-8"),
                     permitted_classes: [Date, Time],
                     aliases: true)
    rescue Psych::SyntaxError
      nil
    end

    # The date the stored record was last fetched, as written by the
    # builder (`fetched:`). A record without it counts as never fetched.
    #
    # @return [Date, nil]
    def fetched_on(name)
      Date.parse(read(name)["fetched"].to_s)
    rescue StandardError
      nil
    end

    def exist?(name)
      File.exist?(path_for(name))
    end

    def path_for(name)
      name = name.to_s.sub(/\.yaml\z/, "")
      File.join(@dir, "#{name}.yaml")
    end
  end
end
