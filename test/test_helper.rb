# frozen_string_literal: true

# When TEST_INSTALLED_GEM is set, use the installed gem instead of local lib
# This is useful for CD testing to verify the published gem works correctly
$LOAD_PATH.unshift File.expand_path("../lib", __dir__) unless ENV["TEST_INSTALLED_GEM"]

require_relative "support/helper/mock_aws_credentials"
Helper::MockAwsCredentials.install

require "valkey"
require_relative "support/test_cluster"

require "minitest/autorun"
require "minitest/mock"
require 'minitest/reporters'

require_relative 'support/helper/generic'
require_relative 'support/helper/version'
require_relative 'support/helper/client'
require_relative 'support/helper/cluster'
require_relative 'support/helper/fork'
require_relative 'support/helper/parameterized'
require_relative 'support/helper/search_capability'
require_relative 'support/helper/module_client'
require_relative 'support/helper/search_module'

Minitest::Reporters.use! Minitest::Reporters::SpecReporter.new

$VERBOSE = true

PORT        = Integer(ENV["VALKEY_PORT"] || 6379)
SSL_PORT    = Integer(ENV["VALKEY_SSL_PORT"] || 6380) # SSL-enabled Valkey for SSL/TLS tests
DB          = 15
TIMEOUT = Float(ENV["TIMEOUT"] || 5.0) # Increased from 3.0 to 5.0 for CI stability
LOW_TIMEOUT = Float(ENV["LOW_TIMEOUT"] || 0.01) # for blocking-command tests

# When SKIP_TLS_TESTS is set to "true", TLS/SSL tests are skipped gracefully.
# This is used on macOS CI where Docker-based TLS server setup is unavailable.
SKIP_TLS_TESTS = ENV["SKIP_TLS_TESTS"] == "true"

CLUSTER_NODES = 6.times.map do |index|
  { host: "127.0.0.1", port: 7000 + index }
end

Dir[File.expand_path("lint/**/*.rb", __dir__)].each do |test_file|
  require test_file
end

# Load valkey shared test modules
Dir[File.expand_path("integration/valkey/**/*.rb", __dir__)].each do |test_file|
  require test_file
end
