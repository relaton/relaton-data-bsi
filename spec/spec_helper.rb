# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)
require "bsi_fetcher"

require "webmock/rspec"
WebMock.disable_net_connect!

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.order = :random
end
