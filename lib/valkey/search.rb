# frozen_string_literal: true

class Valkey
  # Structured builder API for Valkey Search (FT.*) commands.
  module Search
    # Sort orders shared by FT.SEARCH SORTBY and FT.AGGREGATE SORTBY.
    SORT_ORDERS = { asc: "ASC", desc: "DESC" }.freeze
    # Cluster shard-scope flags shared by SEARCH/AGGREGATE/INFO.
    SHARD_SCOPES = { all_shards: "ALLSHARDS", some_shards: "SOMESHARDS" }.freeze
    # Cluster consistency flags shared by SEARCH/AGGREGATE/INFO.
    CONSISTENCY = { consistent: "CONSISTENT", inconsistent: "INCONSISTENT" }.freeze
    # TODO: Remove DIALECTS in the next major release (#469).

    # Query dialects accepted by Valkey-native search (only DIALECT 2).
    #
    # @deprecated Will be removed in the next major release with the `dialect:`
    #   options: valkey-search supports only DIALECT 2, which is also the default.
    DIALECTS = [2].freeze
    # FT.AGGREGATE REDUCE functions with a {Reducer} class method. Not
    # enforced as a closed set — {Reducer.new} accepts any function name so a
    # server-added reducer doesn't require a client release — but it is the
    # single source of truth for generating `Reducer.count`/`.sum`/etc. below,
    # so the class methods and their docs can't drift out of sync with each
    # other.
    REDUCER_FUNCTIONS = %w[COUNT COUNT_DISTINCT SUM MIN MAX AVG STDDEV].freeze
    # FT.CREATE's ON clause: the index's underlying key type ({CreateOptions}).
    DATA_TYPES = { hash: "HASH", json: "JSON" }.freeze
    # VECTOR field DISTANCE_METRIC values ({VectorField}).
    DISTANCE_METRICS = { l2: "L2", ip: "IP", cosine: "COSINE" }.freeze
    # VECTOR field element types: FLOAT32 plus the valkey-search 1.3.0
    # half-precision types FLOAT16 (IEEE 754 half precision) and BFLOAT16
    # (truncated IEEE 754 single precision). Packing is the caller's
    # responsibility -- GLIDE does not convert vector bytes between types.
    # The engine may refuse to create or load a BFLOAT16 index on a host
    # without hardware support.
    VECTOR_TYPES = %w[FLOAT32 FLOAT16 BFLOAT16].freeze
    # FT.INFO's scope: which node(s) to report on ({InfoOptions}).
    SCOPES = { local: "LOCAL", primary: "PRIMARY", cluster: "CLUSTER" }.freeze

    # Look up a symbol/string against a wire-token map, raising a uniform
    # ArgumentError on an unknown value. Shared by the enum-like option
    # validations (data type, distance metric, shard scope, consistency).
    #
    # @param [Hash{Symbol=>String}] map - valid values mapped to wire tokens
    # @param [Symbol, String] value - the caller-supplied value (case-insensitive)
    # @param [String] label - human label for the error message
    #
    # @return [String] the wire token
    #
    # @raise [ArgumentError] when value is not a key of map
    def self.lookup_token(map, value, label)
      map.fetch(value.to_s.downcase.to_sym) do
        raise ArgumentError, "unknown #{label} #{value.inspect}; expected one of #{map.keys.inspect}"
      end
    end

    # Emit a deprecation warning attributed to the first caller outside the
    # gem, so it points at user code whether the option was passed to a
    # builder directly or as a keyword argument to a command method.
    #
    # @param [String] message - the deprecation message
    #
    # @return [void]
    #
    # @api private
    def self.warn_deprecated(message)
      library_root = File.expand_path("..", __dir__)
      uplevel = caller_locations(0).index { |location| !location.absolute_path.to_s.start_with?(library_root) }
      warn(message, uplevel: uplevel)
    end

    # Validate a DIALECT value against the Valkey-native supported set.
    #
    # @param [Integer, nil] dialect - requested dialect (nil emits nothing)
    #
    # @return [Integer, nil] the validated dialect
    #
    # @raise [ArgumentError] when the dialect is unsupported
    #
    # @deprecated Will be removed in the next major release with the `dialect:`
    #   options: valkey-search supports only DIALECT 2, which is also the default.
    def self.normalize_dialect(dialect)
      # TODO: Remove normalize_dialect in the next major release (#469).
      return nil if dialect.nil?
      return dialect if DIALECTS.include?(dialect)

      raise ArgumentError, "unsupported dialect #{dialect.inspect}; Valkey-native search supports #{DIALECTS.inspect}"
    end

    # Flatten a PARAMS hash to its `PARAMS <nargs> <k> <v>...` token run, or [] when
    # empty/nil. Keys are stringified; values pass through (coerced at the FFI
    # boundary).
    #
    # @param [Hash, nil] params
    #
    # @return [Array] the PARAMS token run (empty when there are no params)
    def self.params_tokens(params)
      return [] if params.nil? || params.empty?

      flat = params.flat_map { |k, v| [k.to_s, v] }
      ["PARAMS", flat.length, *flat]
    end

    # Append pre-validated trailing cluster flag tokens (shard scope, then
    # consistency) to args, skipping nils. Callers validate/convert via
    # {lookup_token} at construction time so a bad value fails fast.
    #
    # @param [Array] args - the token array being built (mutated in place)
    # @param [String, nil] shard_scope_token - the wire token (e.g. "ALLSHARDS")
    # @param [String, nil] consistency_token - the wire token (e.g. "CONSISTENT")
    #
    # @return [Array] args
    def self.append_cluster_flags(args, shard_scope_token, consistency_token)
      args << shard_scope_token unless shard_scope_token.nil?
      args << consistency_token unless consistency_token.nil?
      args
    end
  end
end

require "valkey/search/fields"
require "valkey/search/create_options"
require "valkey/search/cursor"
require "valkey/search/query"
require "valkey/search/aggregate"
require "valkey/search/hybrid"
require "valkey/search/info"
