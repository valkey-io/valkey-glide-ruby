# frozen_string_literal: true

require "fileutils"
require "json"
require "securerandom"
require "timeout"

module ValkeyTests
  module OpenTelemetry
    TRACES_FILE = "/tmp/valkey_ruby_test_traces.json"
    METRICS_FILE = "/tmp/valkey_ruby_test_metrics.json"
    DEFAULT_TIMEOUT = 15.0  # seconds
    POLL_INTERVAL = 0.5     # seconds
    TRACE_ID_BYTES = 16
    SPAN_ID_BYTES = 8
    SAMPLED_TRACE_FLAGS = 1
    ROOT_PARENT_SPAN_ID = "0" * 16

    def setup
      super if defined?(super)
      # Wait a moment for any in-flight spans from previous tests to flush
      # The flush_interval_ms is 100ms, so 200ms should be enough
      sleep 0.2
      cleanup_test_files
      # Ensure OTel is initialized for all tests in this module
      ensure_otel_initialized
    end

    def teardown
      cleanup_test_files
      ::Valkey::OpenTelemetry.set_parent_span_context_provider(nil)
      super if defined?(super)
    end

    def cleanup_test_files
      [TRACES_FILE, METRICS_FILE].each do |file|
        FileUtils.rm_f(file)
      end
    end

    # Initialize OTel if not already initialized
    def ensure_otel_initialized
      return if ::Valkey::OpenTelemetry.initialized?

      ::Valkey::OpenTelemetry.init(
        traces: {
          endpoint: "file://#{TRACES_FILE}",
          sample_percentage: 100
        },
        metrics: {
          endpoint: "file://#{METRICS_FILE}"
        },
        flush_interval_ms: 100
      )
    end

    # Helper method to wait for spans to be exported with retry logic
    def wait_for_spans(span_file_path, expected_span_names, expected_counts: nil, timeout: DEFAULT_TIMEOUT,
                       trace_id: nil)
      start_time = Time.now

      loop do
        elapsed = Time.now - start_time

        if elapsed >= timeout
          # Timeout - build diagnostic message
          unless File.exist?(span_file_path) && File.size(span_file_path).positive?
            raise "Timeout waiting for spans. Span file #{span_file_path} does not exist or is empty"
          end

          span_names = read_span_names(span_file_path, trace_id: trace_id)
          actual_counts = count_spans(span_names, expected_span_names)

          raise "Timeout waiting for spans. Expected #{expected_counts}, but found #{actual_counts}" if expected_counts

          raise "Timeout waiting for spans. Expected #{expected_span_names}, but found #{span_names.uniq}"

        end

        # Check if file exists and is readable
        if File.exist?(span_file_path) && File.size(span_file_path).positive?
          begin
            span_names = read_span_names(span_file_path, trace_id: trace_id)

            if check_spans_ready(span_names, expected_span_names, expected_counts)
              return true # Success!
            end
          rescue JSON::ParserError
            # File might be partially written, continue waiting
          end
        end

        sleep POLL_INTERVAL
      end
    end

    # The exporter is process-global, so earlier tests' spans can arrive late; trace_id filters them out.
    def read_span_names(file_path, trace_id: nil)
      read_spans(file_path, trace_id: trace_id).map { |span| span["name"] }
    end

    # Gives this test's spans a unique trace id, since earlier tests' spans can arrive late. Reset in teardown.
    def use_unique_trace
      trace_id = SecureRandom.hex(TRACE_ID_BYTES)
      span_id = SecureRandom.hex(SPAN_ID_BYTES)
      ::Valkey::OpenTelemetry.set_parent_span_context_provider do
        { trace_id: trace_id, span_id: span_id, trace_flags: SAMPLED_TRACE_FLAGS, tracestate: nil }
      end
      trace_id
    end

    # Check if expected spans are present
    def check_spans_ready(span_names, expected_span_names, expected_counts)
      if expected_counts
        # Check specific counts
        expected_counts.each do |span_name, expected_count|
          actual_count = span_names.count(span_name)
          return false if actual_count < expected_count
        end
        true
      else
        # Just check presence
        expected_span_names.all? { |name| span_names.include?(name) }
      end
    end

    # Count occurrences of expected spans
    def count_spans(span_names, expected_span_names)
      counts = {}
      expected_span_names.each do |name|
        counts[name] = span_names.count(name)
      end
      counts
    end

    # Read full span objects (not just names) from the exported file, so tests can
    # assert on trace_id/parent_span_id to prove parent-context propagation.
    def read_spans(file_path, trace_id: nil)
      spans = []
      File.readlines(file_path).each do |line|
        spans << JSON.parse(line)
      rescue JSON::ParserError
        # Skip malformed lines
      end
      spans = spans.select { |span| span["trace_id"] == trace_id } if trace_id
      spans
    end

    # Polls the metrics file's "resource" object, so tests assert what glide-core's OpenTelemetry
    # SDK actually resolved, not just the OTEL_RESOURCE_ATTRIBUTES env var this gem builds.
    def wait_for_metrics_resource(timeout: DEFAULT_TIMEOUT)
      start_time = Time.now
      loop do
        if File.exist?(METRICS_FILE) && File.size(METRICS_FILE).positive?
          begin
            resource = File.readlines(METRICS_FILE).map { |line| JSON.parse(line)["resource"] }.compact.last
            return resource if resource
          rescue JSON::ParserError
            # File might be partially written, continue waiting
          end
        end

        raise "Timeout waiting for metrics export to #{METRICS_FILE}" if Time.now - start_time >= timeout

        sleep POLL_INTERVAL
      end
    end

    # Test 1: Initialization with file exporter
    def test_initialization_with_file_exporter
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?

      ::Valkey::OpenTelemetry.init(
        traces: {
          endpoint: "file://#{TRACES_FILE}",
          sample_percentage: 100
        },
        metrics: {
          endpoint: "file://#{METRICS_FILE}"
        },
        flush_interval_ms: 100
      )

      assert ::Valkey::OpenTelemetry.initialized?
      assert_equal "file://#{TRACES_FILE}", ::Valkey::OpenTelemetry.config[:traces][:endpoint]
      assert_equal 100, ::Valkey::OpenTelemetry.config[:traces][:sample_percentage]
      assert_equal "file://#{METRICS_FILE}", ::Valkey::OpenTelemetry.config[:metrics][:endpoint]
      assert_equal 100, ::Valkey::OpenTelemetry.config[:flush_interval_ms]
    end

    # Test 2: Singleton initialization
    def test_ignores_second_initialization
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      original_config = ::Valkey::OpenTelemetry.config.dup

      # Capture warning
      _output, err = capture_io do
        ::Valkey::OpenTelemetry.init(
          traces: {
            endpoint: "file:///tmp/different_file.json",
            sample_percentage: 50
          }
        )
      end

      # Config should remain unchanged
      assert_equal original_config, ::Valkey::OpenTelemetry.config
      assert_match(/already initialized/, err)
    end

    # Test 3: Commands work with OpenTelemetry enabled
    def test_commands_work_with_opentelemetry_enabled
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      client = ::Valkey.new(host: "localhost", port: 6379)

      # Commands should work normally
      assert_equal "OK", client.set("otel_test_key", "value")
      assert_equal "value", client.get("otel_test_key")

      client.close
    end

    # Test 4: Pipeline works with OpenTelemetry enabled
    def test_pipeline_works_with_opentelemetry_enabled
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      client = ::Valkey.new(host: "localhost", port: 6379)

      results = client.pipelined do |pipeline|
        pipeline.set("key1", "value1")
        pipeline.set("key2", "value2")
        pipeline.get("key1")
        pipeline.get("key2")
      end

      assert_equal %w[OK OK value1 value2], results

      client.close
    end

    # Test 5: Span export verification (matching Java/Python tests)
    def test_span_export_to_file
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      # Clean up before test
      cleanup_test_files
      trace_id = use_unique_trace

      client = ::Valkey.new(host: "localhost", port: 6379)

      # Execute commands that should generate spans
      client.set("test_key_1", "value1")
      client.get("test_key_1")

      client.close

      # Wait for spans to be flushed with retry logic
      wait_for_spans(
        TRACES_FILE,
        %w[SET GET],
        expected_counts: { "SET" => 1, "GET" => 1 },
        timeout: 10.0,
        trace_id: trace_id
      )

      # Verify file was created and contains spans
      assert File.exist?(TRACES_FILE)
      span_names = read_span_names(TRACES_FILE, trace_id: trace_id)

      assert_includes span_names, "SET"
      assert_includes span_names, "GET"
      assert_equal 1, span_names.count("SET")
      assert_equal 1, span_names.count("GET")
    end

    # Test 6: Multiple commands span export
    def test_multiple_commands_span_export
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      cleanup_test_files
      trace_id = use_unique_trace

      client = ::Valkey.new(host: "localhost", port: 6379)

      # Execute multiple commands
      5.times { |index| client.set("multi_key_#{index}", "value#{index}") }
      5.times { |index| client.get("multi_key_#{index}") }
      client.ping
      client.del("multi_key_0", "multi_key_1")

      client.close

      # Wait for all spans
      wait_for_spans(
        TRACES_FILE,
        %w[SET GET PING DEL],
        expected_counts: { "SET" => 5, "GET" => 5, "PING" => 1, "DEL" => 1 },
        timeout: 10.0,
        trace_id: trace_id
      )

      span_names = read_span_names(TRACES_FILE, trace_id: trace_id)

      assert_equal 5, span_names.count("SET")
      assert_equal 5, span_names.count("GET")
      assert_equal 1, span_names.count("PING")
      assert_equal 1, span_names.count("DEL")
    end

    # Test 7: Batch/Pipeline span export
    def test_batch_span_export
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      cleanup_test_files
      trace_id = use_unique_trace

      client = ::Valkey.new(host: "localhost", port: 6379)

      # Execute pipeline
      results = client.pipelined do |pipeline|
        pipeline.set("batch_key_1", "v1")
        pipeline.set("batch_key_2", "v2")
        pipeline.get("batch_key_1")
        pipeline.get("batch_key_2")
      end

      assert_equal %w[OK OK v1 v2], results

      client.close

      # Wait for batch span
      wait_for_spans(
        TRACES_FILE,
        ["Batch"],
        expected_counts: { "Batch" => 1 },
        timeout: 10.0,
        trace_id: trace_id
      )

      span_names = read_span_names(TRACES_FILE, trace_id: trace_id)

      assert_includes span_names, "Batch"
      assert_equal 1, span_names.count("Batch")
    end

    # Test 8: Sampling percentage (low sampling)
    def test_sampling_percentage
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      # NOTE: This test is probabilistic, so we just verify the system doesn't crash
      # We can't reliably test exact sampling rates due to randomness

      assert ::Valkey::OpenTelemetry.initialized?

      client = ::Valkey.new(host: "localhost", port: 6379)

      # Execute many commands - with 100% sampling all should be traced
      20.times { |index| client.set("sample_key_#{index}", "value") }

      client.close

      # Just verify no errors occurred
      # Actual sampling verification would be non-deterministic
    end

    # Test 9: A registered parent_span_context_provider makes the command span a
    # child of the given remote context (single-command / send_command path).
    def test_command_span_is_child_of_parent_context_when_provider_registered
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      cleanup_test_files

      trace_id = "4bf92f3577b34da6a3ce929d0e0e4736"
      span_id = "00f067aa0ba902b7"

      ::Valkey::OpenTelemetry.set_parent_span_context_provider do
        { trace_id: trace_id, span_id: span_id, trace_flags: SAMPLED_TRACE_FLAGS, tracestate: nil }
      end

      client = ::Valkey.new(host: "localhost", port: 6379)
      client.set("otel_parent_ctx_key", "value")
      client.close

      wait_for_spans(TRACES_FILE, %w[SET], expected_counts: { "SET" => 1 }, timeout: 10.0, trace_id: trace_id)

      span = read_spans(TRACES_FILE, trace_id: trace_id).find { |exported_span| exported_span["name"] == "SET" }
      refute_nil span, "expected a SET span to be exported"
      assert_equal trace_id, span["trace_id"]
      assert_equal span_id, span["parent_span_id"]
    end

    # Test 9b: Without a provider the command span is a root span. ECHO is sent by no other test,
    # so a late span from another test cannot satisfy this one.
    def test_command_span_is_root_without_parent_context
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      cleanup_test_files

      client = ::Valkey.new(host: "localhost", port: 6379)
      client.echo("otel_root_span")
      client.close

      wait_for_spans(TRACES_FILE, %w[ECHO], expected_counts: { "ECHO" => 1 }, timeout: 10.0)

      span = read_spans(TRACES_FILE).find { |exported_span| exported_span["name"] == "ECHO" }
      assert_equal ROOT_PARENT_SPAN_ID, span["parent_span_id"]
    end

    # Test 10: Same as above, but for the non-transactional pipeline/batch path
    # (send_batch_commands), which creates one Batch span for the whole pipeline.
    def test_batch_span_is_child_of_parent_context_when_provider_registered
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      cleanup_test_files

      trace_id = "5bf92f3577b34da6a3ce929d0e0e4737"
      span_id = "11f067aa0ba902b8"

      ::Valkey::OpenTelemetry.set_parent_span_context_provider do
        { trace_id: trace_id, span_id: span_id, trace_flags: SAMPLED_TRACE_FLAGS, tracestate: nil }
      end

      client = ::Valkey.new(host: "localhost", port: 6379)
      client.pipelined do |pipeline|
        pipeline.set("otel_parent_ctx_batch_1", "v1")
        pipeline.get("otel_parent_ctx_batch_1")
      end
      client.close

      wait_for_spans(TRACES_FILE, ["Batch"], expected_counts: { "Batch" => 1 }, timeout: 10.0, trace_id: trace_id)

      span = read_spans(TRACES_FILE, trace_id: trace_id).find { |exported_span| exported_span["name"] == "Batch" }
      refute_nil span, "expected a Batch span to be exported"
      assert_equal trace_id, span["trace_id"]
      assert_equal span_id, span["parent_span_id"]
    end

    # Test 11: auto-detected process.* attributes reach the exported metrics resource -
    # exercising the real glide-core OpenTelemetry SDK, not a stubbed FFI call.
    def test_auto_detected_resource_attributes_appear_in_exported_metrics
      skip("OpenTelemetry tests only run on standalone mode") if cluster_mode?
      assert ::Valkey::OpenTelemetry.initialized?

      client = ::Valkey.new(host: "localhost", port: 6379)
      client.set("otel_resource_test_key", "value")
      client.close

      resource = wait_for_metrics_resource

      assert_equal Process.pid.to_s, resource["process.pid"]
      assert_equal $PROGRAM_NAME, resource["process.command"]
      assert_equal RUBY_ENGINE, resource["process.runtime.name"]
      assert_equal RUBY_VERSION, resource["process.runtime.version"]
      assert_equal RUBY_DESCRIPTION, resource["process.runtime.description"]
    end
  end
end
