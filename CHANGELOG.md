# Changelog

Release notes are published on [GitHub Releases](https://github.com/valkey-io/valkey-glide-ruby/releases), drafted from PR titles. This file is no longer updated and is kept for history.

GLIDE Ruby follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Latest

### Added

### Changed

### Removed

### Fixed

## [1.2.0]

### Added

- Added support for the `search_coordinator` connection option to route cluster `FT.SEARCH` and `FT.AGGREGATE` to a random shard. ([#456](https://github.com/valkey-io/valkey-glide-ruby/pull/456))
- Added support for `hsetex(key, *attrs, ...)` with multiple fields and the `fnx:`, `fxx:`, `ex:`, `px:`, `exat:`, `pxat:`, and `keepttl:` options matching redis-rb, and the `nx:` and `xx:` key conditions with Valkey 9.1 or later. ([#447](https://github.com/valkey-io/valkey-glide-ruby/pull/447))
- Added support for SET IFNE with Valkey 9.2 or later. ([#440](https://github.com/valkey-io/valkey-glide-ruby/pull/440))
- Added support for SET IFEQ with Valkey 8.1 or later. ([#449](https://github.com/valkey-io/valkey-glide-ruby/pull/449))
- Added support for `DELEX` with Valkey 9.2 or later. ([#451](https://github.com/valkey-io/valkey-glide-ruby/pull/451))
- Added support for valkey-search 1.3 in the `FT.*` API: ([#412](https://github.com/valkey-io/valkey-glide-ruby/pull/412))
  - `ft_hybrid(index, search_arm, vsim_arm, options = nil, **kwargs)` with `HybridSearchArm.new(query, yield_score_as: nil)`, `HybridVsimArm.new(field, vector, k: nil, ef_runtime: nil, yield_score_as: nil, filter: nil)`, `HybridVsimFilter.new(expression, policy: nil)`, `HybridCombine.rrf(constant: nil, window: nil, yield_score_as: nil)`, `HybridCombine.linear(alpha: nil, beta: nil, window: nil, yield_score_as: nil)`, `HybridCombine.function(expr, window: nil, yield_score_as: nil)`, `HybridOptions.new(combine: nil, load: nil, clauses: nil, with_cursor: nil, timeout: nil, params: nil)`, and the `HybridFilterPolicy` constants `ADHOC` and `BATCHES`
  - `ft_cursor_read(index, cursor_id, count: nil)`, `ft_cursor_del(index, cursor_id)`, and `WithCursor.new(count: nil, maxidle: nil)` for `AggregateOptions` and `HybridOptions`
  - `in_keys:`, `count:` and `with_scores:` on `SearchOptions` and `ft_search`, and a `score` attribute on `SearchResult::Document`
  - `add_scores:` and `with_cursor:` on `AggregateOptions` and `ft_aggregate`, `LoadField.new(field_identifier, as: nil)` in `load:`, and the `Reducer.to_list(property, as: nil)`, `Reducer.first_value(property, by: nil, order: nil, as: nil)` and `Reducer.random_sample(property, size, as: nil)` reducers
  - `FLOAT16` and `BFLOAT16` vector types and `filter:` and `score_field:` on `CreateOptions`

### Changed

- Updated the GLIDE Core dependency to the 2.7.0 RC1 commit. ([#467](https://github.com/valkey-io/valkey-glide-ruby/pull/467))
- Deprecated `hsetex(key, field, value, seconds)` in favor of `hsetex(key, field, value, ex: seconds)`; the deprecated form warns when called and will be removed in the next major release. ([#447](https://github.com/valkey-io/valkey-glide-ruby/pull/447))
- Deprecated the `dialect:` option of `SearchOptions` and `AggregateOptions`, since valkey-search supports only DIALECT 2; it warns when used and will be removed in the next major release. ([#471](https://github.com/valkey-io/valkey-glide-ruby/pull/471))
- Deprecated the `sortable:` option of `TextField`, `TagField` and `NumericField`, since it does not affect indexing or queries; it warns when used and will be removed in the next major release. ([#471](https://github.com/valkey-io/valkey-glide-ruby/pull/471))
- Deprecated the `weight:` option of `TextField`, since valkey-search accepts only `1.0`; it warns when used and will be removed in the next major release. ([#471](https://github.com/valkey-io/valkey-glide-ruby/pull/471))
- Deprecated the `RequestType` constants `FT_ALIAS_ADD`, `FT_ALIAS_DEL`, `FT_ALIAS_LIST`, `FT_ALIAS_UPDATE`, `FT_EXPLAIN`, `FT_EXPLAIN_CLI` and `FT_PROFILE`, since valkey-search does not implement them; they will be removed in the next major release. ([#471](https://github.com/valkey-io/valkey-glide-ruby/pull/471))
- Changed server error replies to raise `Valkey::NoScriptError`, `Valkey::WrongTypeError`, `Valkey::OutOfMemoryError` and `Valkey::PermissionError` with the server's own error text as the message, as redis-rb does; `READONLY`, `MASTERDOWN` and `WRONGPASS` replies now raise `Valkey::ReadOnlyError`, `Valkey::ConnectionError` and `Valkey::CannotConnectError` instead of `Valkey::CommandError`. **Breaking.** ([#414](https://github.com/valkey-io/valkey-glide-ruby/pull/414))

### Removed

### Fixed

## [1.1.0]

### Added

- Added the Apache 2.0 project license, project notice, and redis-rb MIT license to distributed gems. ([#411](https://github.com/valkey-io/valkey-glide-ruby/pull/411))
- Added support for `sismember_if_exists(key, member)` with Valkey 9.2 or later. ([#383](https://github.com/valkey-io/valkey-glide-ruby/pull/383))
- Added support for `delifeq(key, value)` with Valkey 9.0 or later. ([#382](https://github.com/valkey-io/valkey-glide-ruby/pull/382))
- Added support for `Valkey::ReadFrom::AZ_AFFINITY_ALL_NODES` to prefer all nodes in the client's availability zone before other nodes. ([#349](https://github.com/valkey-io/valkey-glide-ruby/pull/349))
- Added support for `hgetdel(key, *fields)` with Valkey 9.1 or later. ([#348](https://github.com/valkey-io/valkey-glide-ruby/pull/348))
- Added support for IAM authentication through `Valkey::IamAuthConfig`, the `iam_config:` connection option, `refresh_iam_token`, and the ElastiCache and MemoryDB service types. ([#342](https://github.com/valkey-io/valkey-glide-ruby/pull/342))
- Added support for custom OpenTelemetry resource attributes through `Valkey::OpenTelemetry.init(resource_attributes:)`, including automatic process attributes without replacing values already set in `OTEL_RESOURCE_ATTRIBUTES`. ([#325](https://github.com/valkey-io/valkey-glide-ruby/pull/325))
- Added support for setting the `CLIENT SETINFO LIB-NAME` value with the `lib_name:` and `client_info_tag:` connection options. ([#246](https://github.com/valkey-io/valkey-glide-ruby/pull/246))
- Added support for `FT.CREATE`, `FT.DROPINDEX`, `FT.INFO`, `FT.SEARCH`, and `FT.AGGREGATE` through `Valkey::Search` builders, with structured `FT.SEARCH` results. ([#295](https://github.com/valkey-io/valkey-glide-ruby/pull/295))
- Added support for inline Pub/Sub subscriptions and message reads through `subscribe`, `unsubscribe`, `get_pubsub_message`, and `try_get_pubsub_message`. ([#308](https://github.com/valkey-io/valkey-glide-ruby/pull/308))
- Added support for pattern subscriptions, nonblocking lazy subscription changes, and callback-based Pub/Sub delivery. ([#316](https://github.com/valkey-io/valkey-glide-ruby/pull/316))
- Added support for sharded Pub/Sub in cluster mode through `ssubscribe`, `sunsubscribe`, their lazy variants, and `publish(..., sharded: true)`. ([#317](https://github.com/valkey-io/valkey-glide-ruby/pull/317))
- Added support for inspecting Pub/Sub channels, subscriber counts, and connection subscription state. ([#320](https://github.com/valkey-io/valkey-glide-ruby/pull/320))
- Added support for queuing Pub/Sub commands in `pipelined` and `multi`. ([#329](https://github.com/valkey-io/valkey-glide-ruby/pull/329))
- Added support for Alpine Linux on x86_64 and aarch64. ([#143](https://github.com/valkey-io/valkey-glide-ruby/pull/143))
- Added support for propagating W3C trace context into command and pipeline spans through `Valkey::OpenTelemetry.set_parent_span_context_provider` and `parent_span_context_provider:`. ([#161](https://github.com/valkey-io/valkey-glide-ruby/pull/161))
- Added Sigstore build-provenance attestations to gems published on RubyGems.org. ([#338](https://github.com/valkey-io/valkey-glide-ruby/pull/338))

### Changed

- Changed `publish` to accept positional arguments as `publish(channel, message, sharded: false)`, matching redis-rb. ([#432](https://github.com/valkey-io/valkey-glide-ruby/pull/432))
- Prevented `client(:subcommand)` from invoking private methods, so custom `Valkey` subclasses must make any dispatched `client_*` handlers public. ([#246](https://github.com/valkey-io/valkey-glide-ruby/pull/246))
- Trimmed whitespace from string `client_az` values and rejected blank values when an availability-zone affinity strategy is selected. ([#349](https://github.com/valkey-io/valkey-glide-ruby/pull/349))
- Changed `eval`, `evalsha`, their read-only variants, and `script_load` to execute server commands, accept integer key counts, and report missing scripts instead of reloading them automatically. ([#227](https://github.com/valkey-io/valkey-glide-ruby/pull/227))
- Changed the default RESP protocol to RESP3, in line with other GLIDE clients. ([#331](https://github.com/valkey-io/valkey-glide-ruby/pull/331))

### Removed

- Removed raw-token options, `ft(:subcommand)`, unsupported `FT.*` wrappers, and the `dd:` option from the Search API; use `call` for raw Search commands. ([#295](https://github.com/valkey-io/valkey-glide-ruby/pull/295))

### Fixed

- fix(ruby): stopped a client created in a forked child from being killed by `SIGTRAP` on macOS after the parent used Valkey. ([#420](https://github.com/valkey-io/valkey-glide-ruby/pull/420))
- Stopped echoing `ssl_params` values, including private keys, in connection errors, and accepted PEM text for `ca_file`, `cert`, and `key`. ([#428](https://github.com/valkey-io/valkey-glide-ruby/pull/428))
- Required TLS for IAM authentication, rejecting IAM configurations without TLS during client creation. ([#397](https://github.com/valkey-io/valkey-glide-ruby/pull/397))
- Rejected `cluster_mode: true` without an explicit seed node instead of connecting to the standalone default. ([#344](https://github.com/valkey-io/valkey-glide-ruby/pull/344))
- Treated empty `lib_name:` and `client_info_tag:` values as unset so they no longer produce invalid library names. ([#246](https://github.com/valkey-io/valkey-glide-ruby/pull/246))
- Placed the `xpending` `idle:` filter in the correct command position and omitted it only when its value is `nil`. ([#300](https://github.com/valkey-io/valkey-glide-ruby/pull/300))
- Raised `Valkey::InheritedError` instead of terminating the process when a child process uses a client created before `fork()`. ([#302](https://github.com/valkey-io/valkey-glide-ruby/pull/302))
- Preserved successful pipeline and transaction replies when another queued command fails, added `multi(exception: false)`, distinguished queue-time aborts with `Valkey::ExecAbortError`, and retained float and error values in transaction results. ([#299](https://github.com/valkey-io/valkey-glide-ruby/pull/299))
- Restored `blpop`, `brpop`, `blmove`, `rpoplpush`, and `brpoplpush`, with the deprecated pop-push methods delegated to `lmove` and `blmove`. ([#220](https://github.com/valkey-io/valkey-glide-ruby/pull/220))
- Released the Ruby global VM lock while creating a client so other Ruby threads can continue running during connection setup. ([#316](https://github.com/valkey-io/valkey-glide-ruby/pull/316))
- Sized FFI argument-length buffers for the platform's `unsigned long` width to prevent memory corruption on platforms where it is four bytes. ([#338](https://github.com/valkey-io/valkey-glide-ruby/pull/338))
- Built Linux release binaries against glibc 2.17 for compatibility with supported Linux distributions. ([#232](https://github.com/valkey-io/valkey-glide-ruby/pull/232))

## [1.0.0] - 2026-08-12

### Added

- Published the first general availability release.

[1.2.0]: https://github.com/valkey-io/valkey-glide-ruby/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/valkey-io/valkey-glide-ruby/releases/tag/v1.1.0
[1.0.0]: https://github.com/valkey-io/valkey-glide-ruby/releases/tag/v1.0.0
