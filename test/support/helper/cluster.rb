# frozen_string_literal: true

module Helper
  module Cluster
    include Generic

    @test_cluster = nil

    class << self
      attr_accessor :test_cluster

      def cluster_addresses
        if ENV["CLUSTER_ENDPOINTS"]
          parse_endpoints(ENV["CLUSTER_ENDPOINTS"])
        elsif test_cluster
          test_cluster.addresses
        else
          start_cluster
          test_cluster.addresses
        end
      end

      def start_cluster
        return if test_cluster

        @test_cluster = Valkey::TestCluster.new(
          cluster_mode: true,
          tls: ENV["CLUSTER_TLS"] == "true",
          load_module: parse_module_paths(ENV.fetch("CLUSTER_MODULES", nil))
        )
      end

      def stop_cluster
        test_cluster&.close
        @test_cluster = nil
      end

      private

      def parse_endpoints(endpoints_str)
        return [] if endpoints_str.nil? || endpoints_str.empty?

        endpoints_str.split(",").map do |endpoint|
          parts = endpoint.strip.rpartition(":")
          host = parts[0]
          port_str = parts[2]
          { host: host, port: port_str.to_i }
        end
      end

      def parse_module_paths(modules_str)
        return nil if modules_str.nil? || modules_str.empty?

        modules_str.split(",").map(&:strip)
      end
    end

    def init(valkey)
      valkey.flushdb
      valkey
    rescue Valkey::CannotConnectError
      puts <<-MSG
        Cannot connect to Valkey.

        Make sure Valkey Cluster Node is running on localhost, port #{PORT_CLUSTER_MODE}.
      MSG
      exit 1
    rescue Valkey::ReadOnlyError
      # In cluster mode, flushdb might hit a read-only replica
      # This is acceptable during test setup
      valkey
    rescue Valkey::CommandError => error
      raise unless error.message.include?("read only replica")

      valkey
    end

    # Raises rather than returning a sentinel version, which would turn every omit_version gate into a skip.
    def version
      info = valkey.info
      ver = extract_version_from_info(info)
      unless Version.parseable?(ver)
        raise "Could not determine a usable server version from INFO " \
              "(got: #{ver.inspect} from #{info.class})"
      end

      Version.new(ver)
    end

    def cluster_mode?
      true
    end

    private

    # Extracts a server version from an INFO reply. A cluster INFO fans out, so the reply
    # may be a flat field Hash, a per-node Hash, an Array of node replies, or a raw String.
    def extract_version_from_info(info)
      case info
      when Hash
        info["valkey_version"] || info["redis_version"] ||
          min_version(info.values)
      when Array
        min_version(info)
      when String
        # Anchor to the start of a line so an unrelated field that merely ends in
        # "valkey_version" (e.g. "other_valkey_version:9.9.9") cannot be latched.
        ::Regexp.last_match(1) if info =~ /^(?:valkey|redis)_version:(\S+)/
      end
    end

    # Smallest usable version across node replies, or nil when none report one. Minimum, not
    # maximum: a gate must reflect the weakest node, and it does not depend on hash ordering.
    # Unparseable values are dropped rather than ranked: they sort below every real version.
    def min_version(entries)
      Array(entries)
        .filter_map { |entry| extract_version_from_info(entry) }
        .select { |ver| Version.parseable?(ver) }
        .min_by { |ver| Version.new(ver) }
    end

    def _new_client(options = {})
      addresses = Helper::Cluster.cluster_addresses
      nodes = addresses.empty? ? CLUSTER_NODES : addresses
      Valkey.new(options.merge(nodes: nodes, timeout: TIMEOUT, cluster_mode: true))
    end
  end
end
