# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

class TestLoggerIntegration < Minitest::Test
  LIB_DIR = File.expand_path("../../../lib", __dir__)
  LOG_SCRIPT = <<~RUBY
    require "valkey"

    Valkey::Logger.init(level: :warn, file_name: "ruby-logger")
    Valkey::Logger.log(:warn, "integration", ARGV.fetch(0))
  RUBY

  def test_log_writes_to_file
    message = "Ruby logger integration: café"
    Dir.mktmpdir("valkey-logger") do |log_dir|
      arguments = ENV["TEST_INSTALLED_GEM"] ? [] : ["-I#{LIB_DIR}"]
      _, stderr, status = Open3.capture3(
        { "GLIDE_LOG_DIR" => log_dir, "RUST_LOG" => nil },
        RbConfig.ruby, *arguments, "-e", LOG_SCRIPT, "--", message,
        chdir: log_dir
      )

      assert_predicate status, :success?, stderr
      logs = Dir.glob(File.join(log_dir, "ruby-logger*"))
      assert_includes logs.map { |path| File.read(path, encoding: "UTF-8") }.join, message, stderr
    end
  end
end
