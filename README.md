
# Valkey GLIDE for Ruby

Valkey General Language Independent Driver for the Enterprise (GLIDE) is the official open-source Valkey client library, part of the [Valkey](https://valkey.io) organization. The Ruby gem (`valkey-glide-rb`) wraps [Valkey GLIDE Core](https://github.com/valkey-io/valkey-glide), giving Ruby applications the performance and reliability of the GLIDE core.

## Features

- **Community and Open Source**: Developed in the open under the Valkey organization; contributions welcome.
- **Reliability**: Built with best practices learned from over a decade of operating Redis OSS-compatible services.
- **Performance**: Optimized for high performance and low latency via the Rust-based GLIDE core.
- **High Availability**: Cluster-aware routing, reconnection, and fault tolerance.
- **Cross-Language Consistency**: Same core driver as Python, Java, Node.js, and Go clients.
- **Observability**: Native OpenTelemetry tracing, client statistics, and process-wide logging.

## Documentation

- **Valkey GLIDE Documentations**: [glide.valkey.io](https://glide.valkey.io/)
- **Supported Valkey Commands**: [GLIDE supported commands](https://glide.valkey.io/commands/supported-commands/)
- **Migrating from redis-rb**: [Migration guide](docs/migration.md)
- **Supported engine versions**: [valkey-glide README: Supported Engine Versions](https://github.com/valkey-io/valkey-glide/blob/main/README.md#supported-engine-versions)

## Supported Engine Versions

| Engine Type | 6.2 | 7.0 | 7.1 | 7.2 | 8.0 | 8.1 | 9.0 | 9.1 | 9.2 |
|-------------|-----|-----|-----|-----|-----|-----|-----|-----|-----|
| Valkey      | -   | -   | -   | ✓   | ✓   | ✓   | ✓   | ✓   | ✓   |
| Redis OSS   | ✓   | ✓   | ✓   | ✓   | -   | -   | -   | -   | -   |

## Getting Started

### System Requirements

- glibc 2.17+ or musl 1.2.3+
- Ruby 3.0+

#### Supported OS

The following platforms are tested in CI:
- Ubuntu 24 (x86_64 and arm64)
- Alpine Linux 3 (x86_64 and arm64, via musl targets)
- macOS 14+ (Apple silicon / arm64)

**Notes:** valkey-glide-rb depends on the compiled Rust core. For unsupported OS like Intel Mac, you 
will need to build Valkey GLIDE manually.

### Installation and Setup

Install from RubyGems:

```bash
gem install valkey-glide-rb
```

Or add to your `Gemfile`:

```ruby
gem "valkey-glide-rb"
```

Verify installation:

```bash
ruby -e 'require "valkey"; puts Valkey::VERSION'
```

## Basic Examples

### Standalone Mode

```ruby
require "valkey"

client = Valkey.new(host: "localhost", port: 6379)

client.set("mykey", "hello world")
# => "OK"

client.get("mykey")
# => "hello world"

client.close
```

### Cluster Mode

```ruby
nodes = [
  { host: "127.0.0.1", port: 7000 },
  { host: "127.0.0.1", port: 7001 },
  { host: "127.0.0.1", port: 7002 },
  { host: "127.0.0.1", port: 7003 },
  { host: "127.0.0.1", port: 7004 },
  { host: "127.0.0.1", port: 7005 }
]

client = Valkey.new(nodes: nodes, cluster_mode: true)
client.set("foo", "bar")
client.get("foo")
# => "bar"
```

### Connection Options

| Option | Description |
|--------|-------------|
| `host`, `port` | Server address (default `127.0.0.1:6379`) |
| `url` | `redis://`, `rediss://`, `valkey://`, or `valkeys://` URI (merged with explicit options) |
| `db` | Database index (standalone only) |
| `password`, `username` | Authentication |
| `iam_config` | A `Valkey::IamAuthConfig` for AWS IAM authentication. Requires `username` and TLS (`ssl: true`), and cannot be combined with `password`. |
| `timeout` | Request timeout in seconds (default `5.0`) |
| `connect_timeout` | Connection timeout in seconds |
| `ssl`| Enable TLS if true |
| `ssl_params` | TLS options {`ca_file`, `cert`, `key`, `ca_path`, `root_certs`}. `ca_file`, `cert` and `key` each accept a file path, PEM text, or an OpenSSL object. |
| `cluster_mode` | Enable cluster client |
| `nodes` | Array of `{ host:, port: }` hashes |
| `protocol` | `:resp3` (default) or `:resp2`|
| `client_name` | `CLIENT SETNAME` value |
| `lib_name` | Full override of the `CLIENT SETINFO LIB-NAME` value (default `GlideRuby`). Accepts a `String`, a `Symbol`, or `nil`. Validated by glide-core: printable ASCII excluding space, `(` and `)`, plus at most one matched trailing `(tag)`; an invalid value raises `Valkey::CannotConnectError` at client creation. An empty value falls back to the default. |
| `client_info_tag` | Appends a parenthesized tag to the resolved library name while keeping the base token intact — e.g. `GlideRuby(my-framework:1.0)`, or `<lib_name>(<tag>)` when combined with `lib_name`. An empty tag is treated as absent (no suffix). Like `lib_name`, the composed value is validated by glide-core. Note the resolved library name is visible to anyone who can run `CLIENT LIST`/`CLIENT INFO` and may appear in server logs, so do not put secrets or sensitive tenant identifiers in it. Preferred over `lib_name` for framework attribution because it preserves GLIDE adoption visibility. |
| `reconnect_attempts`, `reconnect_delay`, `reconnect_delay_max` | Connection retry strategy |
| `read_from` | Read routing: the `Valkey::ReadFrom::*` constants `PRIMARY`, `PREFER_REPLICA`, `AZ_AFFINITY`, `AZ_AFFINITY_REPLICAS_AND_PRIMARY`, and `AZ_AFFINITY_ALL_NODES`. `AZ_AFFINITY_ALL_NODES` routes read-only cluster commands equally across the slot's primary and replicas in `client_az`, falling back to all nodes for the slot when none match. All AZ-affinity strategies require `client_az` to be set. |
| `client_az` | Availability-zone identifier for AZ-affinity routing (e.g. `"us-west-2a"`). String values are trimmed; empty and whitespace-only strings are treated as unset. |
| `inflight_requests_limit`  | Maximum concurrent in-flight requests (non-negative integer) |
| `lazy_connect` | Delay the actual connection until the first command is sent |
| `search_coordinator` | Cluster mode only. When `true`, routes `FT.SEARCH` and `FT.AGGREGATE` (without `WITH_CURSOR` or `LOCAL_ONLY`) to a random shard. Requires the valkey-search coordinator on every shard. Defaults to `false`. |
| `periodic_checks` | Cluster topology health checks: `{ manual_interval: { duration_in_sec: N } }` or `{ disabled: true }`. Accepted (as a no-op) on standalone connections. |
| `pubsub_reconciliation_interval_ms` | Positive unsigned 32-bit integer interval in milliseconds controlling Pub/Sub subscription reconciliation |

## Logging

`Valkey::Logger` writes to the same native logger as the GLIDE core, to the console or to files.

```ruby
# Console logging at info level (configures only once per process)
Valkey::Logger.init(level: :info)

# File logging; replaces any existing configuration
Valkey::Logger.set_logger_config(level: :debug, file_name: "my-app")

Valkey::Logger.log(:info, "my-app", "service started")

# Skip building expensive messages that would be filtered out
Valkey::Logger.log(:debug, "my-app", expensive_dump) if Valkey::Logger.enabled?(:debug)

# Attach an exception (class, message and backtrace are appended)
begin
  risky_call
rescue StandardError => error
  Valkey::Logger.log(:error, "my-app", "risky call failed", error: error)
end

# Disable logging
Valkey::Logger.set_logger_config(level: :off)
```

Levels are `:error`, `:warn`, `:info`, `:debug`, `:trace` and `:off`; the default is `:warn`. The configuration is
process-wide. Log files are written to the directory in `GLIDE_LOG_DIR` (default `./glide-logs`) and rotate hourly.
Reconfiguring changes where future messages are written; earlier messages stay where they were.

## Forking Support

A Ruby client currently have limited forking support. After each fork you need to recreate the Valkey instance.

> **Note:** a client created before the fork raises `Valkey::InheritedError` in the child. Create a new client in the child instead. The parent can keep using Valkey before and after the fork.

## Building and Testing

For AI-assisted development, see [AGENTS.md](./AGENTS.md) and [CLAUDE.md](./CLAUDE.md).

Contributing: [CONTRIBUTING.md](./CONTRIBUTING.md).

For setting up your local development, see [DEVELOPER.md](./DEVELOPER.md)

## Community and Feedback

Join the community on Valkey Slack to ask questions and share feedback: [Join Valkey Slack](https://join.slack.com/t/valkey-oss-developer/shared_invite/zt-2nxs51chx-EB9hu9Qdch3GMfRcztTSkQ).

Report issues: [valkey-glide-ruby issues](https://github.com/valkey-io/valkey-glide-ruby/issues).

## License

Apache-2.0. See [LICENSE](./LICENSE) in the repository.
