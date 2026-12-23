# frozen_string_literal: true

class Valkey
  # OpenTelemetry integration for Valkey GLIDE Ruby client.
  #
  # This module provides integration with the OpenTelemetry implementation
  # built into the Valkey GLIDE core (Rust FFI layer). Unlike typical Ruby
  # OpenTelemetry instrumentation, this directly configures the native
  # OpenTelemetry exporter in the Rust layer.
  #
  # @example Initialize with HTTP collector
  #   Valkey::OpenTelemetry.init(
  #     traces: {
  #       endpoint: "http://localhost:4318/v1/traces",
  #       sample_percentage: 10
  #     },
  #     metrics: {
  #       endpoint: "http://localhost:4318/v1/metrics"
  #     },
  #     flush_interval_ms: 5000
  #   )
  #
  # @example Initialize with gRPC collector
  #   Valkey::OpenTelemetry.init(
  #     traces: {
  #       endpoint: "grpc://localhost:4317",
  #       sample_percentage: 1
  #     },
  #     metrics: {
  #       endpoint: "grpc://localhost:4317"
  #     }
  #   )
  #
  # @example Initialize with file exporter (for testing)
  #   Valkey::OpenTelemetry.init(
  #     traces: {
  #       endpoint: "file:///tmp/valkey_traces.json",
  #       sample_percentage: 100
  #     },
  #     metrics: {
  #       endpoint: "file:///tmp/valkey_metrics.json"
  #     }
  #   )
  #
  # @example Attach extra resource attributes (process.* is attached automatically)
  #   Valkey::OpenTelemetry.init(
  #     traces: { endpoint: "http://localhost:4318/v1/traces" },
  #     resource_attributes: { "host.ip" => "10.0.0.1", "host.name" => "web-1" }
  #   )
  #
  # Note: the `file://` trace exporter does not include resource attributes in its output (only
  # the `file://` metrics exporter does) - this is a limitation of glide-core's file span
  # exporter, not of {init}'s resource_attributes: handling. Attributes still reach non-file
  # (HTTP/gRPC) trace exporters normally.
  module OpenTelemetry
    @initialized = false
    @config = nil
    @parent_span_context_provider = nil

    class << self
      # Initialize OpenTelemetry in the Valkey GLIDE core.
      #
      # This method can only be called once per process. Subsequent calls will
      # be ignored with a warning.
      #
      # @param traces [Hash, nil] Traces configuration
      # @option traces [String] :endpoint The endpoint URL (required)
      #   Supported formats:
      #   - HTTP: http://localhost:4318/v1/traces
      #   - gRPC: grpc://localhost:4317
      #   - File: file:///absolute/path/to/traces.json
      # @option traces [Integer] :sample_percentage Sample percentage 0-100 (default: 1)
      #   Keep low (1-5%) in production for performance
      #
      # @param metrics [Hash, nil] Metrics configuration
      # @option metrics [String] :endpoint The endpoint URL (required)
      #   Same format as traces endpoint
      #
      # @param flush_interval_ms [Integer, nil] Flush interval in milliseconds (default: 5000)
      #   Must be a positive integer
      #
      # @param parent_span_context_provider [Proc, nil] Optional callable returning a Hash describing
      #   the current application span context (see {set_parent_span_context_provider}). Equivalent to
      #   calling {set_parent_span_context_provider} separately; provided here for convenience.
      #
      # @param resource_attributes [Hash, nil] Extra OpenTelemetry resource attributes (e.g.
      #   `"host.ip"`, `"host.name"`) to attach to every span/metric, merged with attributes this
      #   gem auto-detects (`process.pid`, `process.command`, `process.runtime.name`/`.version`/
      #   `.description`). A key given here wins over the same key already present in
      #   `OTEL_RESOURCE_ATTRIBUTES` (e.g. `k8s.*` injected by a platform sidecar). Keys/values are
      #   transported via `OTEL_RESOURCE_ATTRIBUTES`, which is a comma-separated `key=value` list;
      #   a `,` in a key or value, or a `=` in a key, is replaced with `_` rather than
      #   percent-encoded, since the pinned `opentelemetry-rust` does not percent-decode that env
      #   var. A `=` inside a *value* is preserved.
      #
      # @raise [ArgumentError] if neither traces nor metrics is provided
      # @raise [ArgumentError] if sample_percentage is not between 0-100
      # @raise [ArgumentError] if resource_attributes is not a Hash
      # @raise [RuntimeError] if initialization fails
      #
      # @return [void]
      def init(traces: nil, metrics: nil, flush_interval_ms: nil, parent_span_context_provider: nil,
               resource_attributes: nil)
        if @initialized
          warn "Valkey::OpenTelemetry already initialized - ignoring new configuration"
          return
        end

        # Validate input
        raise ArgumentError, "At least one of traces or metrics must be provided" if traces.nil? && metrics.nil?

        if traces && traces[:sample_percentage]
          sample = traces[:sample_percentage]
          unless sample.is_a?(Integer) && sample >= 0 && sample <= 100
            raise ArgumentError, "sample_percentage must be an integer between 0 and 100, got: #{sample}"
          end
        end

        if flush_interval_ms && (!flush_interval_ms.is_a?(Integer) || flush_interval_ms <= 0)
          raise ArgumentError, "flush_interval_ms must be a positive integer, got: #{flush_interval_ms}"
        end

        unless resource_attributes.nil? || resource_attributes.is_a?(Hash)
          raise ArgumentError, "resource_attributes must be a Hash, got: #{resource_attributes.class}"
        end

        # Build the configuration
        # keep_alive needs to be referenced so not to be GC'd before init_open_telemetry
        # TODO: Refactor per https://github.com/valkey-io/valkey-glide-ruby/issues/179
        config, keep_alive = build_config(traces, metrics, flush_interval_ms)

        error_ptr = with_resource_attributes_env(resource_attributes) { Bindings.init_open_telemetry(config) }
        keep_alive.clear # Needed to avoid linter warning.

        unless error_ptr.null?
          error_msg = error_ptr.read_string
          Bindings.free_c_string(error_ptr)
          raise "Failed to initialize OpenTelemetry: #{error_msg}"
        end

        @initialized = true
        @config = { traces: traces, metrics: metrics, flush_interval_ms: flush_interval_ms }
        set_parent_span_context_provider(parent_span_context_provider) if parent_span_context_provider

        puts "✅ Valkey OpenTelemetry initialized successfully"
        puts "   Traces: #{traces ? traces[:endpoint] : 'disabled'}"
        puts "   Metrics: #{metrics ? metrics[:endpoint] : 'disabled'}"
      end

      # Check if OpenTelemetry has been initialized.
      #
      # @return [Boolean] true if initialized
      def initialized?
        @initialized
      end

      # Determine if the current request should be sampled based on the configured sample percentage.
      #
      # @return [Boolean] true if the request should be sampled
      def should_sample?
        return false unless @initialized
        return false unless @config&.dig(:traces)

        sample_percentage = @config.dig(:traces, :sample_percentage) || 1
        rand(100) < sample_percentage
      end

      # Get the current OpenTelemetry configuration.
      #
      # @return [Hash, nil] the configuration hash or nil if not initialized
      attr_reader :config

      # Register a callable that returns the current application span context, so that
      # spans created for Valkey commands become children of it instead of independent
      # root spans. This is how distributed tracing context (e.g. from the Rails request
      # span) is propagated into the native OpenTelemetry spans created for each command.
      #
      # @param callable [Proc, nil] Called with no arguments before each command. Must return
      #   either nil (no active context - the command gets an independent span) or a Hash with:
      #   - :trace_id [String] 32-character lowercase hex trace ID
      #   - :span_id [String] 16-character lowercase hex span ID
      #   - :trace_flags [Integer] 0-255
      #   - :tracestate [String, nil] W3C tracestate header, optional
      #   Pass nil (and no block) to clear a previously registered provider.
      #
      # @example
      #   Valkey::OpenTelemetry.set_parent_span_context_provider do
      #     span = ::OpenTelemetry::Trace.current_span
      #     next nil unless span.context.valid?
      #
      #     {
      #       trace_id: span.context.hex_trace_id,
      #       span_id: span.context.hex_span_id,
      #       trace_flags: span.context.trace_flags.sampled? ? 1 : 0,
      #       tracestate: span.context.tracestate.to_s
      #     }
      #   end
      #
      # @return [void]
      def set_parent_span_context_provider(callable = nil, &block)
        @parent_span_context_provider = block || callable
      end

      # Invoke the registered parent-span-context provider (if any) and return a validated
      # context Hash, or nil if no provider is registered, the provider returned nil, the
      # provider raised, or the returned context failed validation.
      #
      # @return [Hash, nil]
      def parent_span_context
        return nil unless @parent_span_context_provider

        ctx = @parent_span_context_provider.call
        return nil if ctx.nil?

        validate_parent_span_context!(ctx)
        ctx
      rescue StandardError => error
        warn "Valkey::OpenTelemetry parent_span_context_provider failed: #{error.message}"
        nil
      end

      # Reset initialization state (for testing only).
      #
      # @api private
      def reset!
        @initialized = false
        @config = nil
        @parent_span_context_provider = nil
      end

      private

      def auto_detected_resource_attributes
        {
          "process.pid" => Process.pid.to_s,
          "process.command" => $PROGRAM_NAME,
          "process.runtime.name" => RUBY_ENGINE,
          "process.runtime.version" => RUBY_VERSION,
          "process.runtime.description" => RUBY_DESCRIPTION
        }
      end

      # opentelemetry-rust does no percent-decoding, so replacing "," or "=" would leak a literal
      # %XX into the resource instead of being decoded back - they're replaced outright, which is
      # lossy for a key/value that legitimately contains one. A value may safely keep "=" (only
      # the *first* "=" in an entry is the key/value separator), but a key may not - an "=" inside
      # a key would merge into the value, so both delimiters are replaced there.
      def sanitize_otel_resource_key(value)
        value.to_s.tr(",=", "__")
      end

      def sanitize_otel_resource_value(value)
        value.to_s.tr(",", "_")
      end

      # Mirrors opentelemetry-rust's own parsing (split on ",", then the first "="), so precedence
      # below can be resolved as a Hash merge instead of relying on the Rust side's own handling of
      # duplicate keys.
      def parse_otel_resource_attributes(value)
        value.to_s.split(",").each_with_object({}) do |entry, hash|
          key, val = entry.split("=", 2)
          hash[key.strip] = val.strip if key && val
        end
      end

      # Weakest-first: auto-detected attributes must not clobber an operator-set
      # OTEL_RESOURCE_ATTRIBUTES, and resource_attributes: must win over both.
      def build_resource_attributes_env(resource_attributes)
        existing = parse_otel_resource_attributes(ENV.fetch("OTEL_RESOURCE_ATTRIBUTES", ""))
        attrs = auto_detected_resource_attributes.merge(existing).merge(resource_attributes || {})

        attrs.map { |key, value| "#{sanitize_otel_resource_key(key)}=#{sanitize_otel_resource_value(value)}" }.join(",")
      end

      # Scoped to the single synchronous init_open_telemetry FFI call, not a lasting mutation.
      def with_resource_attributes_env(resource_attributes)
        original = ENV.fetch("OTEL_RESOURCE_ATTRIBUTES", nil)
        ENV["OTEL_RESOURCE_ATTRIBUTES"] = build_resource_attributes_env(resource_attributes)
        yield
      ensure
        if original.nil?
          ENV.delete("OTEL_RESOURCE_ATTRIBUTES")
        else
          ENV["OTEL_RESOURCE_ATTRIBUTES"] = original
        end
      end

      def validate_parent_span_context!(ctx)
        raise ArgumentError, "parent span context must be a Hash, got: #{ctx.class}" unless ctx.is_a?(Hash)

        unless ctx[:trace_id].is_a?(String) && ctx[:trace_id].match?(/\A[0-9a-f]{32}\z/)
          raise ArgumentError, "trace_id must be a 32-character lowercase hex string, got: #{ctx[:trace_id].inspect}"
        end

        unless ctx[:span_id].is_a?(String) && ctx[:span_id].match?(/\A[0-9a-f]{16}\z/)
          raise ArgumentError, "span_id must be a 16-character lowercase hex string, got: #{ctx[:span_id].inspect}"
        end

        trace_flags = ctx[:trace_flags]
        unless trace_flags.is_a?(Integer) && trace_flags >= 0 && trace_flags <= 255
          raise ArgumentError, "trace_flags must be an integer between 0 and 255, got: #{trace_flags.inspect}"
        end

        tracestate = ctx[:tracestate]
        return if tracestate.nil? || tracestate.is_a?(String)

        raise ArgumentError, "tracestate must be a String or nil, got: #{tracestate.class}"
      end

      # Build the native OpenTelemetry configuration struct from the given options.
      #
      # @param traces [Hash, nil] Traces configuration (see {init})
      # @param metrics [Hash, nil] Metrics configuration (see {init})
      # @param flush_interval_ms [Integer, nil] Flush interval in milliseconds
      #
      # @return [Array(Bindings::OpenTelemetryConfig, Array)] a two-element array of:
      #   - the `config` struct to pass to `Bindings.init_open_telemetry`
      #   - a `keep_alive` array containing references to values in `config`.
      #     This is so the caller can keep them alive in their own scope, otherwise
      #     they may be garbage collected before use.
      #     TODO: Refactor per https://github.com/valkey-io/valkey-glide-ruby/issues/179
      def build_config(traces, metrics, flush_interval_ms)
        config_struct = Bindings::OpenTelemetryConfig.new

        keep_alive = [config_struct]

        # Configure traces if provided
        if traces
          validate_endpoint!(traces[:endpoint], "traces")

          traces_struct = Bindings::OpenTelemetryTracesConfig.new
          endpoint_ptr = FFI::MemoryPointer.from_string(traces[:endpoint])
          traces_struct[:endpoint] = endpoint_ptr

          if traces[:sample_percentage]
            traces_struct[:has_sample_percentage] = true
            traces_struct[:sample_percentage] = traces[:sample_percentage]
          else
            traces_struct[:has_sample_percentage] = false
            traces_struct[:sample_percentage] = 1 # Default
          end

          config_struct[:traces] = traces_struct.pointer
          # Pin the wrapper (owns the endpoint ref) and the endpoint buffer.
          keep_alive.push(traces_struct, endpoint_ptr)
        else
          config_struct[:traces] = FFI::Pointer::NULL
        end

        # Configure metrics if provided
        if metrics
          validate_endpoint!(metrics[:endpoint], "metrics")

          metrics_struct = Bindings::OpenTelemetryMetricsConfig.new
          endpoint_ptr = FFI::MemoryPointer.from_string(metrics[:endpoint])
          metrics_struct[:endpoint] = endpoint_ptr
          config_struct[:metrics] = metrics_struct.pointer
          keep_alive.push(metrics_struct, endpoint_ptr)
        else
          config_struct[:metrics] = FFI::Pointer::NULL
        end

        # Configure flush interval
        if flush_interval_ms
          config_struct[:has_flush_interval_ms] = true
          config_struct[:flush_interval_ms] = flush_interval_ms
        else
          config_struct[:has_flush_interval_ms] = false
          config_struct[:flush_interval_ms] = 5000 # Default
        end

        [config_struct, keep_alive]
      end

      def validate_endpoint!(endpoint, type)
        unless endpoint.is_a?(String) && !endpoint.empty?
          raise ArgumentError, "#{type} endpoint must be a non-empty string"
        end

        # Validate endpoint format
        valid_prefixes = %w[http:// https:// grpc:// file://]
        return if valid_prefixes.any? { |prefix| endpoint.start_with?(prefix) }

        raise ArgumentError, "#{type} endpoint must start with one of: #{valid_prefixes.join(', ')}"
      end
    end
  end
end
