# frozen_string_literal: true

source "https://rubygems.org"

# psych 5.3.0 changes the YAML round-trip that check_data.rb depends on
# (key ordering / quoting). Documented in relaton-data-oiml Gemfile.
gem "psych", "~> 5.2.6"

# relaton is the single combined v3 gem. The BSI flavor lives inside it at
# lib/relaton/bsi/ — its ItemData model is what every record is built with.
gem "relaton",
    git: "https://github.com/relaton/relaton.git",
    branch: "main"

# pubid v2 parses primary docids into structured identifiers for the
# pubid_class-based index-v2.yaml (the IALA convention).
gem "pubid",
    git: "https://github.com/metanorma/pubid.git",
    branch: "main"

# relaton-fetch is the producer side: the shared crawler.yml (relaton/support)
# runs `bundle exec relaton-fetch <dataset>` while this Gemfile names the gem,
# instead of `bundle exec ruby crawler.rb`. Revert this line to roll back.
gem "relaton-fetch", git: "https://github.com/relaton/relaton-fetch.git", branch: "main"

# relaton main depends on rubyzip ~> 3.7 (relaton#264); match it —
# crawler.rb compresses index*.yaml → index*.zip.
gem "rubyzip", "~> 3.7"

group :development, :test do
  gem "rspec", "~> 3.13"
  gem "webmock"
end
