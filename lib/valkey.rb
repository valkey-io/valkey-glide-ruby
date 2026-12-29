# frozen_string_literal: true

require "ffi"
require "json"
require "uri"

require "valkey/version"
require "valkey/request_type"
require "valkey/response_type"
require "valkey/read_from"
require "valkey/request_error_type"
require "valkey/bindings"
require "valkey/utils"
require "valkey/search"
require "valkey/commands"
require "valkey/errors"
require "valkey/future"
require "valkey/pipeline"
require "valkey/opentelemetry"
require "valkey/logger"
require "valkey/route"
require "valkey/service_type"
require "valkey/iam_auth_config"
require "valkey/pubsub/pubsub_message"
require "valkey/pubsub/pubsub_state"
require "valkey/pubsub/pubsub_receiver"

class Valkey
  include Utils
  include Commands

  # Default value reported for `CLIENT SETINFO LIB-NAME`. Always sent explicitly, so the
  # reported name does not depend on the native artifact having been compiled with
  # `GLIDE_NAME=GlideRuby`, which is only glide-core's fallback.
  DEFAULT_LIB_NAME = "GlideRuby"

  AZ_READ_STRATEGIES = [
    ReadFrom::AZ_AFFINITY,
    ReadFrom::AZ_AFFINITY_REPLICAS_AND_PRIMARY,
    ReadFrom::AZ_AFFINITY_ALL_NODES
  ].freeze

  PROTOCOL_NAMES = { "resp2" => "RESP2", "2" => "RESP2", "resp3" => "RESP3", "3" => "RESP3" }.freeze
  private_constant :PROTOCOL_NAMES

  # The RESP protocol specified, or nil when left to glide-core's default (RESP3).
  attr_reader :protocol

  # Resolves the effective `CLIENT SETINFO LIB-NAME` value, composing `base(tag)`.
  # An empty override or tag means "not configured" and is omitted. Character
  # validity is glide-core's (see valkey-io/valkey-glide#6891).
  #
  # @param [String, Symbol, nil] lib_name - raw `lib_name` override, may be empty
  # @param [String, Symbol, nil] client_info_tag - raw `client_info_tag`, may be empty
  #
  # @return [String] the effective library name
  #
  # @raise [ArgumentError] if either value is not a String, Symbol or nil, or is a String
  #   whose bytes are invalid or not convertible to UTF-8
  #
  # @api private
  def self.resolve_lib_name(lib_name: nil, client_info_tag: nil)
    base = coerce_client_metadata("lib_name", lib_name)
    tag = coerce_client_metadata("client_info_tag", client_info_tag)

    resolved = base || DEFAULT_LIB_NAME
    tag ? "#{resolved}(#{tag})" : resolved
  end

  # Normalizes a client-identification value to a non-empty String or nil.
  #
  # @param field [String] option name, used in the error message
  # @param value [String, Symbol, nil] the raw configured value
  #
  # @return [String, nil] the value, or nil when absent/empty
  #
  # @raise [ArgumentError] if the value is not a String, Symbol or nil, or is a String
  #   whose bytes are invalid or not convertible to UTF-8
  def self.coerce_client_metadata(field, value)
    return nil if value.nil?

    unless value.is_a?(String) || value.is_a?(Symbol)
      raise ArgumentError,
            "#{field} must be a String, Symbol, or nil, got #{value.class}"
    end

    string = value.to_s
    # Both checks are needed: #valid_encoding? catches invalid bytes in a String already
    # tagged UTF-8; #encode catches bytes not mappable from a non-UTF-8 encoding, where
    # valid_encoding? is vacuously true.
    unless string.valid_encoding?
      raise ArgumentError,
            "#{field} must not contain an invalid #{string.encoding} byte sequence"
    end

    begin
      string = string.encode(Encoding::UTF_8)
    rescue EncodingError => error
      raise ArgumentError,
            "#{field} must be convertible to UTF-8 (#{error.class}: #{error.message})"
    end

    string.empty? ? nil : string
  end
  private_class_method :coerce_client_metadata

  # @param [Boolean] exception - when `true` (the default), a runtime error
  #   from a queued command (e.g. WRONGTYPE) raises the first such error
  #   and aborts the pipeline's futures (see {Future#value}). Pass `false`
  #   to instead leave it in its slot of the returned Array as a
  #   {BaseError} - other commands' replies stay reachable, matching
  #   the server's "no rollback on a runtime error" semantics.
  #
  # @return [Array] command results in pipeline order
  def pipelined(exception: true)
    pipeline = Pipeline.new(cluster_mode: cluster_mode?)

    begin
      yield pipeline

      return [] if pipeline.commands.empty?

      results = send_batch_commands(pipeline.commands, exception: exception)
      pipeline.resolve_futures!(results)
      results
    rescue StandardError
      pipeline.abort_futures!
      raise
    end
  end

  # Creates a standalone or cluster client.
  #
  # @param [Hash] options - connection and client options
  # @option options [Integer] :pubsub_reconciliation_interval_ms - Pub/Sub reconciliation interval in milliseconds
  #
  # @raise [ArgumentError] if cluster mode has no seed source
  def initialize(options = {})
    options = merge_url_options(options)

    if options[:cluster_mode] && options.values_at(:host, :port, :nodes).none?
      raise ArgumentError, "cluster mode requires explicit nodes configuration."
    end

    iam_config = options[:iam_config]
    unless iam_config.nil? || iam_config.is_a?(IamAuthConfig)
      raise ArgumentError, "iam_config must be a Valkey::IamAuthConfig"
    end
    raise ArgumentError, "username is required for iam_config" if iam_config && options[:username].to_s.empty?
    if iam_config && !options[:password].to_s.empty?
      raise ArgumentError, "password and iam_config are mutually exclusive"
    end

    @protocol = options[:protocol]

    # Extract connection parameters
    host = options[:host] || "127.0.0.1"
    port = options[:port] || 6379
    database_id = options[:db] || 0

    # Validate database ID
    raise ArgumentError, "Database ID must be non-negative, got: #{database_id}" if database_id.negative?

    nodes = options[:nodes] || [{ host: host, port: port }]

    # Validate nodes array
    raise ArgumentError, "Nodes array cannot be empty" if nodes.empty?

    # Build URI string
    # Use the first node for standalone mode, or first node for cluster discovery
    first_node = nodes.first
    raise ArgumentError, "First node cannot be nil" if first_node.nil?

    uri_host = first_node[:host]
    uri_port = first_node[:port]

    # Validate host and port
    raise ArgumentError, "Host cannot be nil" if uri_host.nil?
    raise ArgumentError, "Port cannot be nil" if uri_port.nil?
    raise ArgumentError, "Port must be a number" unless uri_port.is_a?(Integer)

    # Determine scheme based on truthy TLS/SSL.
    scheme = options[:ssl] ? "rediss" : "redis"

    # Build URI with authentication if provided
    uri_parts = [scheme, "://"]

    # Add authentication to URI. Use RFC 3986 percent-encoding rather than
    # form-encoding (`CGI.escape`) so a space in the password becomes `%20`,
    # not `+`. The FFI layer decodes userinfo per RFC 3986
    # (`percent_encoding::percent_decode`), which does NOT treat `+` as a
    # space — using CGI.escape would silently corrupt any password containing
    # a literal space. See valkey-glide/issues/6659.
    #
    # We pass an explicit `unsafe` regex — anything outside RFC 3986 §2.3
    # "unreserved" (`ALPHA / DIGIT / - . _ ~`) plus the RFC 2396 "mark" chars
    # (`! ~ * ' ( )`) — because `URI::DEFAULT_PARSER.escape`'s default set
    # leaves `/` and `?` raw in userinfo, which the Rust `url` crate on the
    # FFI side then rejects with "Invalid connection URI". Encoding more is
    # always safe because the FFI decodes uniformly.
    userinfo_unsafe = /[^\-_.!~*'()a-zA-Z0-9]/
    if iam_config
      uri_parts << URI::DEFAULT_PARSER.escape(options[:username], userinfo_unsafe) << "@" if options[:username]
    elsif options[:username] && options[:password]
      uri_parts << URI::DEFAULT_PARSER.escape(options[:username], userinfo_unsafe)
      uri_parts << ":"
      uri_parts << URI::DEFAULT_PARSER.escape(options[:password], userinfo_unsafe)
      uri_parts << "@"
    elsif options[:password]
      uri_parts << ":"
      uri_parts << URI::DEFAULT_PARSER.escape(options[:password], userinfo_unsafe)
      uri_parts << "@"
    end

    # Wrap IPv6 literals in brackets so the host/port separator is unambiguous.
    uri_parts << (uri_host.include?(":") ? "[#{uri_host}]" : uri_host)
    uri_parts << ":"
    uri_parts << uri_port.to_s

    # Add database ID to URI if specified
    uri_parts << "/" << database_id.to_s if database_id.positive?

    uri_str = uri_parts.join

    # Build JSON options for additional configuration
    json_options = {}

    if iam_config
      iam_credentials = {
        "cluster_name" => iam_config.cluster_name,
        "region" => iam_config.region,
        "service_type" => iam_config.service
      }
      unless iam_config.refresh_interval_seconds.nil?
        iam_credentials["refresh_interval_seconds"] = iam_config.refresh_interval_seconds
      end
      json_options["iam_credentials"] = iam_credentials
    end

    # Cluster mode
    json_options["cluster_mode_enabled"] = true if options[:cluster_mode]

    selected_protocol = protocol_name(options[:protocol])
    json_options["protocol"] = selected_protocol if selected_protocol

    # Timeouts
    request_timeout = options[:timeout] || 5.0

    # Validate timeout types
    raise ArgumentError, "Timeout must be a number, got: #{request_timeout.class}" unless request_timeout.is_a?(Numeric)
    raise ArgumentError, "Timeout must be positive, got: #{request_timeout}" if request_timeout <= 0

    json_options["request_timeout"] = (request_timeout * 1000).to_i

    if options[:connect_timeout]
      connect_timeout = options[:connect_timeout]
      unless connect_timeout.is_a?(Numeric)
        raise ArgumentError, "Connect timeout must be a number, got: #{connect_timeout.class}"
      end
      raise ArgumentError, "Connect timeout must be positive, got: #{connect_timeout}" if connect_timeout <= 0

      json_options["connection_timeout"] = (connect_timeout * 1000).to_i
    end

    # Client name (user-configurable)
    json_options["client_name"] = options[:client_name] if options[:client_name]

    json_options["lib_name"] = self.class.resolve_lib_name(
      lib_name: options[:lib_name],
      client_info_tag: options[:client_info_tag]
    )

    # read_from parsing.
    read_from = options[:read_from]
    json_options["read_from"] = read_from if read_from

    # client_az
    client_az = options[:client_az]
    client_az = client_az.strip if client_az.is_a?(String)
    json_options["client_az"] = client_az unless client_az.nil? || client_az == ""

    # TODO: This check should be done at the core. See https://github.com/valkey-io/valkey-glide/issues/7315
    if AZ_READ_STRATEGIES.include?(read_from) && !json_options.key?("client_az")
      raise ArgumentError, "client_az must be set when read_from is #{read_from}"
    end

    if options.key?(:inflight_requests_limit)
      json_options["inflight_requests_limit"] = options[:inflight_requests_limit]
    end

    json_options["lazy_connect"] = options[:lazy_connect] if options.key?(:lazy_connect)

    json_options["search_coordinator"] = options[:search_coordinator] if options.key?(:search_coordinator)

    json_options["periodic_checks"] = build_periodic_checks(options[:periodic_checks]) if options.key?(:periodic_checks)

    if options.key?(:pubsub_reconciliation_interval_ms)
      reconciliation_interval = options[:pubsub_reconciliation_interval_ms]
      unless reconciliation_interval.is_a?(Integer) &&
             reconciliation_interval.positive? &&
             reconciliation_interval <= 0xFFFF_FFFF
        raise ArgumentError,
              "pubsub_reconciliation_interval_ms must be a positive 32-bit integer, " \
              "got: #{reconciliation_interval.inspect}"
      end

      json_options["pubsub_reconciliation_interval_ms"] = reconciliation_interval
    end

    # TLS/SSL certificates
    root_certs = []
    if options[:ssl_params].is_a?(Hash)
      # ca_file - CA certificate file path, PEM text or OpenSSL::X509::Certificate
      root_certs << read_ssl_value(options[:ssl_params][:ca_file], "CA") if options[:ssl_params][:ca_file]

      # Additional root certificates from ca_path
      if options[:ssl_params][:ca_path]
        ca_path = options[:ssl_params][:ca_path]
        raise ArgumentError, "CA path does not exist (pass a directory path)" unless Dir.exist?(ca_path)

        Dir.glob(File.join(ca_path, "*.crt")).each do |cert_file|
          root_certs << File.binread(cert_file) if File.readable?(cert_file)
        end
        Dir.glob(File.join(ca_path, "*.pem")).each do |cert_file|
          root_certs << File.binread(cert_file) if File.readable?(cert_file)
        end
      end

      # cert - file path, PEM text or OpenSSL::X509::Certificate
      json_options["client_cert"] = read_ssl_value(options[:ssl_params][:cert], "Cert") if options[:ssl_params][:cert]

      # key - file path, PEM text or OpenSSL::PKey
      json_options["client_key"] = read_ssl_value(options[:ssl_params][:key], "Key") if options[:ssl_params][:key]

      # Direct root_certs array support
      root_certs.concat(options[:ssl_params][:root_certs]) if options[:ssl_params][:root_certs].is_a?(Array)
    end

    json_options["root_certs"] = root_certs unless root_certs.empty?

    # Connection retry strategy
    if options[:reconnect_attempts] || options[:reconnect_delay] || options[:reconnect_delay_max]
      number_of_retries = options[:reconnect_attempts] || 1
      base_delay = options[:reconnect_delay] || 0.5
      max_delay = options[:reconnect_delay_max]

      # Validate reconnection parameters
      unless number_of_retries.is_a?(Integer)
        raise ArgumentError, "Reconnect attempts must be an integer, got: #{number_of_retries.class}"
      end

      if number_of_retries.negative?
        raise ArgumentError,
              "Reconnect attempts must be non-negative, got: #{number_of_retries}"
      end

      raise ArgumentError, "Reconnect delay must be a number, got: #{base_delay.class}" unless base_delay.is_a?(Numeric)
      raise ArgumentError, "Reconnect delay must be positive, got: #{base_delay}" unless base_delay.positive?

      if max_delay
        unless max_delay.is_a?(Numeric)
          raise ArgumentError, "Reconnect delay max must be a number, got: #{max_delay.class}"
        end
        raise ArgumentError, "Reconnect delay max must be positive, got: #{max_delay}" unless max_delay.positive?
      end

      exponent_base = 2

      if max_delay && base_delay.positive? && number_of_retries.positive?
        calculated_base = (max_delay / base_delay)**(1.0 / number_of_retries.to_f)
        exponent_base = [calculated_base.round, 2].max
      end

      factor_ms = (base_delay * 1000).to_i

      json_options["connection_retry_strategy"] = {
        "number_of_retries" => number_of_retries,
        "factor" => factor_ms,
        "exponent_base" => exponent_base,
        "jitter_percent" => 0
      }
    end

    pubsub_config = parse_pubsub_configs(options[:pubsub], protocol: options[:protocol],
                                                           cluster_mode: options[:cluster_mode] ? true : false)
    json_options.merge!(pubsub_config)

    @pubsub_receiver = Valkey::Glide::PubSubReceiver.make(pubsub_configs: options[:pubsub])

    json_str = json_options.empty? ? nil : JSON.generate(json_options)
    # Create client using URI-based FFI function
    client_type = Bindings::ClientType.new
    client_type[:tag] = 1 # SyncClient

    response_ptr = Bindings.create_client_from_uri(
      uri_str,
      json_str,
      client_type,
      @pubsub_receiver.ffi_handler,
      0,
      nil
    )

    res = Bindings::ConnectionResponse.new(response_ptr)

    if res[:conn_ptr].null?
      error_message = res[:connection_error_message]
      Bindings.free_connection_response(response_ptr)
      raise CannotConnectError, error_message
    end

    @pid = Process.pid
    @connection = res[:conn_ptr]
    # Lock for serializing close() (issue #212).
    @close_lock = Mutex.new
    Bindings.free_connection_response(response_ptr)

    # Store cluster mode flag for response handling (MAP returns Hash in cluster, Array in standalone)
    @cluster_mode = options[:cluster_mode] ? true : false

    # Returns GLIDE Core map as a flattened-map array
    # Ex: { "key1" => "value1", "key2" => "value2" } becomes ["key1", "value1", "key2", "value2"]
    # Compatibility for redis-rb 4.x
    @flatten_map = options[:flatten_map] ? true : false

    # Track transactional state for `MULTI` / `EXEC` / `DISCARD` helpers.
    # This avoids Ruby warnings about uninitialised instance variables and
    # gives us a single source of truth for whether we're inside a TX.
    @in_multi = false
    # Track queued commands during MULTI so `EXEC` can map each reply back to
    # the command that produced it (see #reconvert_queued_replies).
    @queued_commands = []
  end

  # True if client is in cluster mode.
  #
  # @return [Boolean]
  def cluster_mode?
    @cluster_mode
  end

  # Closes the client and frees the native connection.
  #
  # @return [void]
  def close
    return unless @close_lock&.try_lock

    begin
      conn = @connection
      @connection = nil

      # Closed before the native handle goes away, so a thread blocked in
      # get_message wakes with nil instead of hanging on a dead client.
      @pubsub_receiver&.close
      # Fork safety: freeing a handle owned by another process aborts this one.
      # The parent still frees it on its own close.
      return if @pid != Process.pid

      Bindings.close_client(conn) unless conn.nil? || conn.null?
    ensure
      @close_lock.unlock
    end
  end

  alias disconnect! close

  # Refreshes the IAM authentication token immediately.
  #
  # Tokens otherwise refresh automatically at the interval configured by
  # {IamAuthConfig}.
  #
  # @return [String] `OK` on success
  #
  # @raise [CommandError] if the client was not configured for IAM authentication
  def refresh_iam_token
    connection_handle = connection!
    result_pointer = Bindings.refresh_iam_token(connection_handle, 0)
    convert_response(result_pointer)
  ensure
    Bindings.free_command_result(result_pointer) if result_pointer && !result_pointer.null?
  end

  # Retrieves client statistics including connection and compression metrics.
  #
  # This method returns detailed statistics about the client's operations,
  # tracked globally across all clients in the process.
  #
  # The Pub/Sub fields include the number of out-of-sync subscription detections
  # (`:subscription_out_of_sync_count`) and the last successful sync timestamp in
  # milliseconds since the Unix epoch (`:subscription_last_sync_timestamp`).
  #
  # @example Get client statistics
  #   client = Valkey.new(host: 'localhost', port: 6379)
  #   client.statistics
  #   # => {
  #     total_connections: 1,
  #     total_clients: 1,
  #     total_values_compressed: 0,
  #     total_values_decompressed: 0,
  #     total_original_bytes: 0,
  #     total_bytes_compressed: 0,
  #     total_bytes_decompressed: 0,
  #     compression_skipped_count: 0,
  #     subscription_out_of_sync_count: 0,
  #     subscription_last_sync_timestamp: 0
  #   }
  #
  # @return [Hash] statistics with connection and compression counters and Pub/Sub metrics
  #
  # @note Statistics are tracked globally and shared across all clients.
  def statistics
    # Call FFI function to get statistics (returns by value)
    stats = Bindings.get_statistics

    # Convert to Ruby hash
    {
      total_connections: stats[:total_connections],
      total_clients: stats[:total_clients],
      total_values_compressed: stats[:total_values_compressed],
      total_values_decompressed: stats[:total_values_decompressed],
      total_original_bytes: stats[:total_original_bytes],
      total_bytes_compressed: stats[:total_bytes_compressed],
      total_bytes_decompressed: stats[:total_bytes_decompressed],
      compression_skipped_count: stats[:compression_skipped_count],
      subscription_out_of_sync_count: stats[:subscription_out_of_sync_count],
      subscription_last_sync_timestamp: stats[:subscription_last_sync_timestamp]
    }
  end

  alias get_statistics statistics

  # Sends a single low-level command to the server, converting the response to
  # a Ruby value. This is the primitive every command method in
  # `lib/valkey/commands/*.rb` is built on. Public (rather than private) because
  # some test helpers (e.g. `test/lint/vector_search_commands.rb`,
  # `test/integration/valkey/connection_lifecycle_test.rb`) call it directly with an
  # explicit receiver to issue commands with no dedicated wrapper method yet
  # (e.g. `DEBUG SLEEP`, raw `HSET` in vector search fixtures).
  #
  # @param [Integer] command_type - request type identifier
  # @param [Array] command_args - command arguments
  # @param [Valkey::Route, nil] route - optional cluster route
  #
  # @yieldparam [Object] response converted Ruby response
  # @yieldreturn [Object] transformed response
  #
  # @return [Object] converted or block-transformed command response
  def send_command(command_type, command_args = [], route: nil, &block)
    conn = connection!

    channel = 0

    # Handle empty command_args case
    if command_args.empty?
      arg_ptrs = FFI::MemoryPointer.new(:pointer, 1)
      arg_lens = FFI::MemoryPointer.new(:ulong, 1)
      arg_ptrs.put_pointer(0, FFI::MemoryPointer.new(1))
      arg_lens.put_ulong(0, 0)
      _buffers = [] # nothing to keep alive
      flattened_args = command_args
    else
      arg_ptrs, arg_lens, _buffers, flattened_args = build_command_args(command_args)
    end

    # Create OpenTelemetry span if sampling is enabled, as a child of the app's current
    # span context when a parent_span_context_provider is registered (see Valkey::OpenTelemetry).
    span_ptr = 0
    if OpenTelemetry.should_sample?
      begin
        parent_ctx = OpenTelemetry.parent_span_context
        span_ptr = if parent_ctx
                     Bindings.create_otel_span_with_trace_context(
                       command_type, parent_ctx[:trace_id], parent_ctx[:span_id],
                       parent_ctx[:trace_flags], parent_ctx[:tracestate]
                     )
                   else
                     Bindings.create_otel_span(command_type)
                   end
      rescue StandardError => error
        # Log error but continue execution - tracing is non-critical
        warn "Failed to create OpenTelemetry span: #{error.message}"
        span_ptr = 0
      end
    end

    begin
      if route
        # Use command_with_route_info when an explicit route is provided.
        route_info, _pinned_bufs = route.to_ffi
        res = Bindings.command_with_route_info(
          conn,
          channel,
          command_type,
          flattened_args.size,
          arg_ptrs,
          arg_lens,
          route_info.to_ptr,
          FFI::Pointer::NULL, # response_buf (NULL = normal response path)
          0,                  # response_buf_len
          span_ptr
        )
      else
        # Use legacy command() for unrouted calls to preserve existing behavior.
        route_str = ""
        route_buf = FFI::MemoryPointer.from_string(route_str)
        res = Bindings.command(
          conn,
          channel,
          command_type,
          flattened_args.size,
          arg_ptrs,
          arg_lens,
          route_buf,
          route_str.bytesize,
          span_ptr
        )
      end

      result = convert_response(res, &block)
    ensure
      # Free the native CommandResult (arena + response + error) to prevent memory leak
      Bindings.free_command_result(res) if res && !res.null?

      # Always drop the span if one was created, even if command fails
      if span_ptr != 0
        begin
          Bindings.drop_otel_span(span_ptr)
        rescue StandardError => error
          # Log but don't raise - span cleanup errors shouldn't break command execution
          warn "Failed to drop OpenTelemetry span: #{error.message}"
        end
      end
    end

    # Track queued commands during MULTI (except for MULTI, EXEC, DISCARD, WATCH, UNWATCH)
    if @in_multi && !@queued_commands.nil?
      tx_commands = [
        RequestType::MULTI, RequestType::EXEC, RequestType::DISCARD,
        RequestType::WATCH, RequestType::UNWATCH
      ]
      if !tx_commands.include?(command_type) && result == "QUEUED"
        @queued_commands << [command_type, command_args.dup, block]
      end
    end

    result
  end

  private

  def protocol_name(protocol)
    return nil if protocol.nil?

    PROTOCOL_NAMES.fetch(protocol.to_s.downcase) do
      raise ArgumentError, "protocol must be :resp2, :resp3, 2 or 3, got #{protocol.inspect}"
    end
  end

  def resp3_protocol?(protocol)
    protocol_name(protocol) != "RESP2"
  end

  # Merges `:url` components under the explicit options. An explicit nil (or an
  # empty host) counts as unset, so it cannot mask the URL value, as in redis-client.
  def merge_url_options(options)
    explicit = options.except(:url)
    explicit = explicit.merge(host: nil) if explicit[:host] == ""

    Utils.parse_redis_url(options[:url]).merge(explicit) do |_key, url_value, explicit_value|
      explicit_value.nil? ? url_value : explicit_value
    end
  end

  # Returns the live native client handle.
  #
  # A handle cannot cross `fork()`: the runtimes and threads behind it live only
  # in the process that created it. A child must build its own client, so this
  # raises rather than handing back an inherited handle. Every FFI call obtains
  # the handle here, so this one check covers all of them.
  def connection!
    # Fork safety.
    if @pid != Process.pid
      raise InheritedError, "Cannot use a client created before fork(). " \
                            "Create a new client in the child process."
    end

    conn = @connection
    raise ConnectionError, "the client is closed" if conn.nil? || conn.null?

    conn
  end

  # Resolves an `ssl_params` `ca_file`, `cert` or `key` value to certificate or key content.
  # Accepts PEM text (a String containing `-----BEGIN `), a file path (any other String),
  # an OpenSSL object (#to_pem / #to_der), or a fallback #to_s.
  # Error messages never include the value: it may be a private key.
  def read_ssl_value(value, label)
    if value.is_a?(String)
      return value if value.include?("-----BEGIN ")

      expected = "(pass a file path, PEM text, or an OpenSSL object)"
      raise ArgumentError, "#{label} file does not exist #{expected}" unless File.exist?(value)
      raise ArgumentError, "#{label} file is not readable #{expected}" unless File.readable?(value)

      begin
        File.binread(value)
      rescue SystemCallError, IOError
        raise ArgumentError, "#{label} file could not be read #{expected}", cause: nil
      end
    # Duck-typing check
    elsif value.respond_to?(:to_pem)
      value.to_pem
    elsif value.respond_to?(:to_der)
      value.to_der
    else
      value.to_s
    end
  end

  def send_batch_commands(commands, exception: true, is_atomic: false)
    # WORKAROUND: The underlying Glide FFI backend has stability issues when
    # batching LITERAL MULTI / EXEC / DISCARD commands (e.g. a `pipelined` block
    # that manually calls `pipeline.multi`/`pipeline.exec`). To avoid native
    # crashes we fall back to issuing those commands sequentially instead of via
    # `Bindings.batch`. This never applies to a real `is_atomic: true` batch
    # (see `multi`'s block form) - that path never contains literal MULTI/EXEC
    # commands, since the server-side transaction wrapping is handled by GLIDE
    # itself based on the `is_atomic` flag, not by commands in the list.
    unless is_atomic
      tx_types = [RequestType::MULTI, RequestType::EXEC, RequestType::DISCARD]

      if commands.any? { |(command_type, _args, _block)| tx_types.include?(command_type) }
        results = []

        commands.each do |command_type, command_args, block|
          res = send_command(command_type, command_args)
          res = block.call(res) if block
          results << res
        end

        return results
      end
    end

    # Checked before allocating any FFI memory below, so a closed client fails fast.
    conn = connection!

    cmds = []
    blocks = []
    buffers = [] # Keep references to prevent GC

    commands.each do |command_type, command_args, block|
      arg_ptrs, arg_lens, arg_bufs, flattened_args = build_command_args(command_args)

      cmd = Bindings::CmdInfo.new
      cmd[:request_type] = command_type
      cmd[:args] = arg_ptrs
      cmd[:arg_count] = flattened_args.size
      cmd[:args_len] = arg_lens
      cmd[:route_info] = FFI::Pointer::NULL

      cmds << cmd
      blocks << block
      buffers << [arg_ptrs, arg_lens, arg_bufs] # Prevent GC
    end

    # Create array of pointers to CmdInfo structs
    cmd_ptrs = FFI::MemoryPointer.new(:pointer, cmds.size)
    cmds.each_with_index do |cmd, command_index|
      cmd_ptrs[command_index].put_pointer(0, cmd.to_ptr)
    end

    batch_info = Bindings::BatchInfo.new
    batch_info[:cmd_count] = cmds.size
    batch_info[:cmds] = cmd_ptrs
    batch_info[:is_atomic] = is_atomic

    batch_options = Bindings::BatchOptionsInfo.new
    batch_options[:retry_server_error] = true
    batch_options[:retry_connection_error] = true
    batch_options[:has_timeout] = false
    batch_options[:timeout] = 0 # No timeout
    batch_options[:route_info] = FFI::Pointer::NULL

    # Create OpenTelemetry span for batch operation if sampling is enabled, as a child of
    # the app's current span context when a parent_span_context_provider is registered.
    span_ptr = 0
    if OpenTelemetry.should_sample?
      begin
        parent_ctx = OpenTelemetry.parent_span_context
        span_ptr = if parent_ctx
                     Bindings.create_batch_otel_span_with_trace_context(
                       parent_ctx[:trace_id], parent_ctx[:span_id], parent_ctx[:trace_flags], parent_ctx[:tracestate]
                     )
                   else
                     Bindings.create_batch_otel_span
                   end
      rescue StandardError => error
        warn "Failed to create OpenTelemetry batch span: #{error.message}"
        span_ptr = 0
      end
    end

    begin
      res = Bindings.batch(
        conn,
        0,
        batch_info,
        exception,
        batch_options.to_ptr,
        span_ptr
      )

      results = convert_response(res)
    ensure
      # Free the native CommandResult (arena + response + error) to prevent memory leak
      Bindings.free_command_result(res) if res && !res.null?

      # Always drop the span if one was created
      if span_ptr != 0
        begin
          Bindings.drop_otel_span(span_ptr)
        rescue StandardError => error
          warn "Failed to drop OpenTelemetry batch span: #{error.message}"
        end
      end
    end

    apply_reply_blocks(results, blocks)

    results
  end

  # Builds the `periodic_checks` extra_options_json value. Accepts
  # `{ manual_interval: { duration_in_sec: N } }` or `{ disabled: true/false }`
  # (symbol or string keys). Only checks shape (Hash present, manual_interval
  # is a Hash) to avoid a NoMethodError -- the core validates values.
  def build_periodic_checks(periodic_checks)
    unless periodic_checks.is_a?(Hash)
      raise ArgumentError, "periodic_checks must be a Hash, got: #{periodic_checks.class}"
    end

    if periodic_checks.key?(:disabled) || periodic_checks.key?("disabled")
      disabled = periodic_checks.key?(:disabled) ? periodic_checks[:disabled] : periodic_checks["disabled"]
      return { "disabled" => disabled }
    end

    manual_interval = periodic_checks[:manual_interval] || periodic_checks["manual_interval"]
    raise ArgumentError, "periodic_checks must contain :manual_interval or :disabled" unless manual_interval.is_a?(Hash)

    duration_in_sec = manual_interval[:duration_in_sec] || manual_interval["duration_in_sec"]

    { "manual_interval" => { "duration_in_sec" => duration_in_sec } }
  end

  # Builds the FFI arg_ptrs/arg_lens/buffers for command_args, flattening nested
  # Array/Hash elements first (mirroring redis-client's CommandBuilder#generate)
  # so callers like hset(key, [field, value]) serialize correctly instead of
  # collapsing into one garbled Array#to_s/Hash#to_s string. Returns the
  # flattened command_args too - callers must size arg_count off this returned
  # array, not their original pre-flatten one, or arg_count goes out of sync
  # with arg_ptrs/arg_lens. Each element's type is checked against the same
  # allow-list redis-client's CommandBuilder#generate uses (String, Symbol,
  # Integer, Float) - anything else, including nil, raises TypeError instead
  # of being silently coerced via #to_s (e.g. nil.to_s => "").
  def build_command_args(command_args)
    # Flatten nested Arrays/Hashes to match redis-client's behavior.
    command_args = command_args.flat_map { |el| el.is_a?(Hash) ? el.flatten : el }

    # For empty arrays, pass NULL pointers as per Rust FFI contract
    # This matches Go's approach which successfully uses nil pointers
    return [FFI::Pointer::NULL, FFI::Pointer::NULL, [], []] if command_args.empty?

    arg_ptrs = FFI::MemoryPointer.new(:pointer, command_args.size)
    arg_lens = FFI::MemoryPointer.new(:ulong, command_args.size)
    buffers = []

    command_args.each_with_index do |arg, argument_index|
      arg = case arg
            when String, Symbol, Integer, Float
              arg.to_s
            else
              raise TypeError, "Unsupported command argument type: #{arg.class}"
            end

      buf = FFI::MemoryPointer.from_string(arg)
      buffers << buf # prevent garbage collection
      arg_ptrs.put_pointer(argument_index * FFI::Pointer.size, buf)
      arg_lens.put_ulong(argument_index * FFI.type_size(:ulong), arg.bytesize)
    end

    [arg_ptrs, arg_lens, buffers, command_args]
  end

  # An inline error slot (see the ResponseType::ERROR case in convert_response)
  # must be left alone here - e.g. Utils::Boolify would otherwise silently coerce
  # an error object to `true` (`value != 0` is true for any non-numeric object),
  # hiding the error. Any BaseError is skipped, since a server error reply can map
  # to a connection error class (READONLY, MASTERDOWN) as well as a CommandError.
  def apply_reply_blocks(results, blocks)
    blocks.each_with_index do |block, command_index|
      results[command_index] = block.call(results[command_index]) if block && !results[command_index].is_a?(BaseError)
    end

    results
  end

  def convert_response(res, &block)
    result = Bindings::CommandResult.new(res)

    if result[:response].null?
      error = result[:command_error]

      case error[:command_error_type]
      when RequestErrorType::EXECABORT
        raise Valkey.make_server_reply_error(error[:command_error_message], default: ExecAbortError)
      when RequestErrorType::UNSPECIFIED
        raise Valkey.make_server_reply_error(error[:command_error_message])
      when RequestErrorType::TIMEOUT
        raise TimeoutError, error[:command_error_message]
      when RequestErrorType::DISCONNECT
        raise ConnectionError, error[:command_error_message]
      when RequestErrorType::CLOSING
        raise ClosedError, error[:command_error_message]
      else
        # A code added by a newer GLIDE Core still has to be a Valkey error.
        raise CommandError, error[:command_error_message]
      end
    end

    result = result[:response]

    convert_response = lambda { |response_item|
      # TODO: handle all types of responses
      case response_item[:response_type]
      when ResponseType::STRING
        response_item[:string_value].read_string(response_item[:string_value_len])
      when ResponseType::INT
        response_item[:int_value]
      when ResponseType::FLOAT
        response_item[:float_value]
      when ResponseType::BOOL
        response_item[:bool_value]
      when ResponseType::ARRAY
        ptr = response_item[:array_value]
        count = response_item[:array_value_len].to_i
        return [] if count.zero? || ptr.null?

        count.times.map do |response_index|
          item = Bindings::CommandResponse.new(ptr + (response_index * Bindings::CommandResponse.size))
          convert_response.call(item)
        end
      when ResponseType::MAP
        return nil if response_item[:array_value].null?

        ptr = response_item[:array_value]
        count = response_item[:array_value_len].to_i
        map = {}

        Array.new(count) do |response_index|
          item = Bindings::CommandResponse.new(ptr + (response_index * Bindings::CommandResponse.size))

          map_key = convert_response.call(Bindings::CommandResponse.new(item[:map_key]))
          map_value = convert_response.call(Bindings::CommandResponse.new(item[:map_value]))

          map[map_key] = map_value
        end

        @flatten_map ? map.to_a.flatten(1) : map
      when ResponseType::SETS
        ptr = response_item[:sets_value]
        count = response_item[:sets_value_len].to_i

        Array.new(count) do |response_index|
          item = Bindings::CommandResponse.new(ptr + (response_index * Bindings::CommandResponse.size))
          convert_response.call(item)
        end
      when ResponseType::NULL
        nil
      when ResponseType::OK
        "OK"
      when ResponseType::ERROR
        # For errors in arrays (like EXEC responses), return an error object
        # instead of raising. The error message is typically in string_value.
        error_msg = if response_item[:string_value].null?
                      "Unknown error"
                    else
                      response_item[:string_value].read_string(response_item[:string_value_len])
                    end
        Valkey.make_server_reply_error(error_msg)
      else
        raise "Unsupported response type: #{response_item[:response_type]}"
      end
    }

    response = convert_response.call(result)

    # Don't run the caller's converter (e.g. Utils::Boolify) over the MULTI-queued
    # "QUEUED" sentinel - send_command's own `result == "QUEUED"` check (used to
    # track queued commands) needs to see the literal string, not e.g. `true`.
    if block_given? && response != "QUEUED"
      block.call(response)
    else
      response
    end
  end

  # Parses and validates the `:pubsub` option into the connection JSON.
  #
  # @example pubsub_configs:
  #   {
  #     subscriptions: {
  #       exact:   ["news", "alerts"],  # exact matches
  #       pattern: ["news.*"],          # glob patterns
  #       sharded: ["shard-chan"]       # cluster mode
  #     },
  #     callback: ->(message, context) { ... },  # callback handler
  #     context: my_app_state                   # callback context
  #   }
  def parse_pubsub_configs(pubsub_configs, protocol: nil, cluster_mode: false)
    subscriptions = (pubsub_configs || {})[:subscriptions] || {}
    return {} if subscriptions.empty?

    validate_pubsub_subscriptions!(subscriptions, protocol: protocol, cluster_mode: cluster_mode)

    { "pubsub_subscriptions" => pubsub_subscriptions_to_ffi(subscriptions) }
  end

  def validate_pubsub_subscriptions!(subscriptions, protocol:, cluster_mode: false)
    unknown_modes = subscriptions.keys - SUBSCRIPTION_MODES.keys
    raise ArgumentError, unknown_pubsub_mode_message(unknown_modes) if unknown_modes.any?
    raise Resp3RequiredError, protocol unless resp3_protocol?(protocol)

    return unless Array(subscriptions[:sharded]).any? && !cluster_mode

    raise ArgumentError, "Sharded Pub/Sub subscriptions are only available in cluster mode."
  end

  def pubsub_subscriptions_to_ffi(subscriptions)
    subscriptions
      .transform_keys { |mode| SUBSCRIPTION_MODES.fetch(mode).to_s }
      .transform_values { |channels| Array(channels).map(&:to_s) }
  end

  def unknown_pubsub_mode_message(unknown_modes)
    "Unknown Pub/Sub subscription mode(s): #{unknown_modes.join(', ')}. " \
      "Valid modes are: #{SUBSCRIPTION_MODES.keys.join(', ')}"
  end
end
