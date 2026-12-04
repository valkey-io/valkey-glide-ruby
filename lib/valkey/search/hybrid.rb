# frozen_string_literal: true

class Valkey
  module Search
    # Keywords used by the FT.HYBRID command.
    module HybridKeywords
      SEARCH = "SEARCH"
      VSIM = "VSIM"
      YIELD_SCORE_AS = "YIELD_SCORE_AS"
      KNN = "KNN"
      K = "K"
      EF_RUNTIME = "EF_RUNTIME"
      FILTER = "FILTER"
      POLICY = "POLICY"
      COMBINE = "COMBINE"
      RRF = "RRF"
      LINEAR = "LINEAR"
      FUNCTION = "FUNCTION"
      CONSTANT = "CONSTANT"
      WINDOW = "WINDOW"
      ALPHA = "ALPHA"
      BETA = "BETA"
      EXPR = "EXPR"
      PARAMS = "PARAMS"
      TIMEOUT = "TIMEOUT"
    end

    # Controls how a VSIM pre-filter ({HybridVsimFilter}) is applied against
    # the vector search. Only meaningful inside a *counted* VSIM FILTER block
    # — valkey-search's uncounted `FILTER <expr>` extension on VSIM (no
    # leading token count) cannot carry a policy at all; the server requires
    # the counted form to accept POLICY.
    module HybridFilterPolicy
      ADHOC = "ADHOC"
      BATCHES = "BATCHES"
    end

    # A pre-filter on the VSIM arm's vector search, written in the same query
    # language the SEARCH arm uses (e.g. `@title:hello`).
    #
    # @example
    #   Valkey::Search::HybridVsimFilter.new("@title:hello")
    #   Valkey::Search::HybridVsimFilter.new("@title:hello",
    #     policy: Valkey::Search::HybridFilterPolicy::BATCHES)
    class HybridVsimFilter
      attr_reader :expression, :policy

      # @param expression [String] the filter expression
      # @param policy [String, nil] one of {HybridFilterPolicy}; forces the
      #   wire-level counted VSIM FILTER form (required for the server to
      #   recognize POLICY at all)
      def initialize(expression, policy: nil)
        @expression = expression
        @policy = policy
      end

      # @return [Array] the FILTER clause tokens — counted form when policy
      #   is set, or when the expression is an integer (the
      #   server would otherwise read it as the argument count); the
      #   uncounted extension form otherwise
      def to_args
        sub_args = []
        sub_args.push(HybridKeywords::POLICY, @policy) unless @policy.nil?
        return [HybridKeywords::FILTER, @expression] if sub_args.empty? && !integer_expression?

        [HybridKeywords::FILTER, 1 + sub_args.length, @expression, *sub_args]
      end

      private

      def integer_expression?
        @expression.to_s.match?(/\A\s*[+-]?\d+\s*\z/)
      end
    end

    # The SEARCH arm of an FT.HYBRID query: an ordinary (non-vector)
    # FT.SEARCH-style text/tag/numeric query, run alongside the VSIM arm and
    # fused with it. A vector query (e.g. a `=>[KNN ...]` clause) is rejected
    # by the server here — use {HybridVsimArm} for the vector half instead.
    #
    # @example
    #   Valkey::Search::HybridSearchArm.new("hello world", yield_score_as: "ss")
    class HybridSearchArm
      attr_reader :query, :yield_score_as

      # @param query [String] the text/tag/numeric query
      # @param yield_score_as [String, nil] exposes this arm's score under
      #   the given column name
      def initialize(query, yield_score_as: nil)
        @query = query
        @yield_score_as = yield_score_as
      end

      # @return [Array] the SEARCH clause tokens
      def to_args
        args = [HybridKeywords::SEARCH, @query]
        args.push(HybridKeywords::YIELD_SCORE_AS, @yield_score_as) unless @yield_score_as.nil?
        args
      end
    end

    # The VSIM arm of an FT.HYBRID query: a vector similarity search against
    # a vector field, run alongside the SEARCH arm and fused with it.
    #
    # The query vector must be a `$name` reference to an entry in
    # {HybridOptions#params}; the server rejects an inline vector.
    #
    # @example
    #   Valkey::Search::HybridVsimArm.new("vec", "$query_vector", k: 10)
    class HybridVsimArm
      attr_reader :field, :vector, :k, :ef_runtime, :yield_score_as, :filter

      # @param field [String] the vector field's identifier, without the
      #   leading `@` (added automatically)
      # @param vector [String] a `$name` reference to an entry in
      #   {HybridOptions#params}
      # @param k [Integer, nil] nearest neighbours to return. Omitting the
      #   whole KNN block (k and ef_runtime both nil) defaults
      #   to 10 server-side.
      # @param ef_runtime [Integer, nil] HNSW search-time effort parameter.
      #   Only valid when the KNN block is written.
      # @param yield_score_as [String, nil] exposes this arm's score (vector
      #   distance) under the given column name
      # @param filter [HybridVsimFilter, nil] a pre-filter on the vector search
      # @raise [ArgumentError] if ef_runtime is set while filter.policy is
      #   HybridFilterPolicy::ADHOC (the server rejects that combination:
      #   "EF_RUNTIME is irrelevant for POLICY ADHOC")
      def initialize(field, vector, k: nil, ef_runtime: nil, yield_score_as: nil, filter: nil)
        if !ef_runtime.nil? && !filter.nil? && filter.policy == HybridFilterPolicy::ADHOC
          raise ArgumentError,
                "ef_runtime is not supported with filter.policy: HybridFilterPolicy::ADHOC " \
                "(the server rejects this combination: \"EF_RUNTIME is irrelevant for POLICY ADHOC\")"
        end

        @field = field
        @vector = vector
        @k = k
        @ef_runtime = ef_runtime
        @yield_score_as = yield_score_as
        @filter = filter
      end

      # @return [Array] the VSIM clause tokens
      def to_args
        field_ref = "@#{@field}"
        args = [HybridKeywords::VSIM, field_ref, @vector]
        knn_sub_args = []
        knn_sub_args.push(HybridKeywords::K, @k) unless @k.nil?
        knn_sub_args.push(HybridKeywords::EF_RUNTIME, @ef_runtime) unless @ef_runtime.nil?
        args.push(HybridKeywords::KNN, knn_sub_args.length, *knn_sub_args) unless knn_sub_args.empty?
        args.push(HybridKeywords::YIELD_SCORE_AS, @yield_score_as) unless @yield_score_as.nil?
        args.concat(@filter.to_args) unless @filter.nil?
        args
      end
    end

    # Abstract base for the COMBINE clause of FT.HYBRID, controlling how the
    # SEARCH and VSIM arms' per-document scores are fused into one ranking.
    # See {HybridCombine.rrf}, {HybridCombine.linear}, {HybridCombine.function}.
    # @abstract
    class HybridCombine
      # @return [Array] the COMBINE clause tokens
      def to_args
        raise NotImplementedError, "#{self.class} must implement #to_args"
      end

      # Fuses the two arms' results using Reciprocal Rank Fusion: each arm's
      # rank (not its raw score) contributes `1 / (constant + rank)`.
      #
      # @param constant [Float, nil] must be non-negative (a negative value
      #   is rejected server-side — it places a pole at rank == -constant)
      # @param window [Integer, nil] how many of each arm's results take part
      # @param yield_score_as [String, nil] exposes the fused score under
      #   this column name instead of the default `__score`
      # @raise [ArgumentError] if constant is negative
      def self.rrf(constant: nil, window: nil, yield_score_as: nil)
        Rrf.new(constant: constant, window: window, yield_score_as: yield_score_as)
      end

      # Fuses the two arms' results linearly:
      # `alpha * search_score + beta * vsim_score`. Writing neither alpha nor
      # beta defaults both to 0.3/0.7 server-side; writing exactly one
      # without the other is rejected by the server as more likely a typo.
      #
      # @param alpha [Float, nil] the SEARCH arm's weight
      # @param beta [Float, nil] the VSIM arm's weight
      # @param window [Integer, nil]
      # @param yield_score_as [String, nil]
      # @raise [ArgumentError] if exactly one of alpha/beta is set
      def self.linear(alpha: nil, beta: nil, window: nil, yield_score_as: nil)
        Linear.new(alpha: alpha, beta: beta, window: window, yield_score_as: yield_score_as)
      end

      # Fuses the two arms' results using a caller-supplied expression,
      # compiled against a context where each arm's score is reachable via
      # its own YIELD_SCORE_AS alias (if any) or the positional defaults
      # `@__search_score` / `@__vector_score`.
      #
      # @param expr [String] the fusion expression
      # @param window [Integer, nil] defaults, if unset, to the widest window
      #   the server allows (not the usual RRF/LINEAR default)
      # @param yield_score_as [String, nil]
      def self.function(expr, window: nil, yield_score_as: nil)
        Function.new(expr, window: window, yield_score_as: yield_score_as)
      end

      class Rrf < HybridCombine
        def initialize(constant: nil, window: nil, yield_score_as: nil)
          super()
          raise ArgumentError, "constant must not be negative" if !constant.nil? && constant.negative?

          @constant = constant
          @window = window
          @yield_score_as = yield_score_as
        end

        def to_args
          sub_args = []
          sub_args.push(HybridKeywords::CONSTANT, @constant) unless @constant.nil?
          sub_args.push(HybridKeywords::WINDOW, @window) unless @window.nil?
          sub_args.push(HybridKeywords::YIELD_SCORE_AS, @yield_score_as) unless @yield_score_as.nil?
          [HybridKeywords::COMBINE, HybridKeywords::RRF, sub_args.length, *sub_args]
        end
      end

      class Linear < HybridCombine
        def initialize(alpha: nil, beta: nil, window: nil, yield_score_as: nil)
          super()
          raise ArgumentError, "alpha and beta must both be set, or both left unset" if alpha.nil? != beta.nil?

          @alpha = alpha
          @beta = beta
          @window = window
          @yield_score_as = yield_score_as
        end

        def to_args
          sub_args = []
          sub_args.push(HybridKeywords::ALPHA, @alpha) unless @alpha.nil?
          sub_args.push(HybridKeywords::BETA, @beta) unless @beta.nil?
          sub_args.push(HybridKeywords::WINDOW, @window) unless @window.nil?
          sub_args.push(HybridKeywords::YIELD_SCORE_AS, @yield_score_as) unless @yield_score_as.nil?
          [HybridKeywords::COMBINE, HybridKeywords::LINEAR, sub_args.length, *sub_args]
        end
      end

      class Function < HybridCombine
        def initialize(expr, window: nil, yield_score_as: nil)
          super()
          @expr = expr
          @window = window
          @yield_score_as = yield_score_as
        end

        def to_args
          sub_args = [HybridKeywords::EXPR, @expr]
          sub_args.push(HybridKeywords::WINDOW, @window) unless @window.nil?
          sub_args.push(HybridKeywords::YIELD_SCORE_AS, @yield_score_as) unless @yield_score_as.nil?
          [HybridKeywords::COMBINE, HybridKeywords::FUNCTION, sub_args.length, *sub_args]
        end
      end
    end

    # Options for the FT.HYBRID command's aggregate-suffix tail, applied
    # after the mandatory SEARCH, VSIM and optional COMBINE clauses (which
    # are passed directly to {Valkey::Commands::VectorSearchCommands#ft_hybrid}, not through
    # this class).
    #
    # @example
    #   Valkey::Search::HybridOptions.new(
    #     combine: Valkey::Search::HybridCombine.rrf(constant: 60),
    #     load: ["title"],
    #     with_cursor: Valkey::Search::WithCursor.new(count: 10))
    class HybridOptions
      attr_reader :combine, :load, :clauses, :with_cursor,
                  :timeout, :params

      # @param combine [HybridCombine, nil] controls how the SEARCH and VSIM
      #   arms' scores are fused. If omitted, the server's own default applies.
      # @param load [Array<String, LoadField>, :all, String, nil] the LOAD
      #   fields, as for {AggregateOptions}. `:all` or `"*"` loads every
      #   field declared in the index, plus both arms' score aliases
      #   automatically (`LOAD *`). An Array loads only the fields passed
      #   here, and must NOT include either arm's yield_score_as alias — the
      #   server rejects that outright even though the alias is otherwise
      #   freely reachable from clauses. With no LOAD clause at all,
      #   FT.HYBRID's default reply is the document key and the fused score.
      # @param clauses [Array<AggregateClause>, nil] FILTER, LIMIT, GROUPBY,
      #   SORTBY and APPLY clauses, reusing {AggregateClause} and its
      #   subclasses verbatim — FT.HYBRID forwards this tail to the same
      #   aggregate pipeline parser FT.AGGREGATE uses. `to_args` always emits
      #   `clauses` after `params`'s own tokens (PARAMS is always present for
      #   FT.HYBRID) — emitting a leading FILTER right after the VSIM arm
      #   would otherwise let the server's VSIM parser claim it as a VSIM
      #   pre-filter instead (see the `vsim_scoped` FILTER handling in
      #   valkey-search's `ft_hybrid_parser.cc`). FT.HYBRID also applies its own
      #   default LIMIT of 10 rows when no {Limit} clause is given here.
      # @param with_cursor [WithCursor, nil] requests a paged reply
      # @param timeout [Integer, nil] overrides the module's timeout, in ms
      # @param params [Hash, nil] param key/value pairs. Must contain the
      #   entry named by the VSIM arm's `$name` vector reference. Also
      #   substituted into clause
      #   expression text (FILTER, APPLY). The SEARCH arm's query text is
      #   not substituted — like FT.SEARCH, a `$name` reference there is
      #   either taken as literal text or rejected, never replaced.
      def initialize(combine: nil, load: nil, clauses: nil,
                     with_cursor: nil, timeout: nil, params: nil)
        @combine = combine
        @load = load
        @clauses = clauses
        @with_cursor = with_cursor
        @timeout = timeout
        @params = params
      end

      # @return [Array] the optional arguments for FT.HYBRID's aggregate-suffix tail
      def to_args
        args = []
        append_load(args)
        args.push(HybridKeywords::TIMEOUT, @timeout) unless @timeout.nil?
        args.concat(Search.params_to_args(@params, params_keyword: HybridKeywords::PARAMS))
        @clauses&.each { |clause| args.concat(clause.to_args) }
        args.concat(@with_cursor.to_args) unless @with_cursor.nil?
        args
      end

      private

      def append_load(args)
        case @load
        when nil then nil
        when :all, "*" then args.push("LOAD", "*")
        when Array
          args.concat(Search.load_fields_to_args(@load))
        else raise ArgumentError, "load must be an Array of fields/LoadField, :all, or nil"
        end
      end
    end
  end
end
