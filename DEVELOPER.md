# Developer Guide

How to set up local development, run the tests, and run RuboCop for the Valkey
GLIDE Ruby client (`valkey-glide-rb`). For architecture and contribution rules,
see [AGENTS.md](./AGENTS.md).

## Prerequisites

- **Ruby** 3.0+ and **Bundler**
- **git** (the repo uses the `valkey-glide` submodule for the native FFI and test tooling)
- **Rust toolchain** ([rustup](https://rustup.rs/)) and **protoc**, needed only to build the native library
- **Python 3**, used by the test suite to start servers with the submodule's `cluster_manager.py`
- A **Valkey** (or Redis OSS) server for integration tests

## Local Setup

```bash
# Clone with the submodule
git clone --recurse-submodules https://github.com/valkey-io/valkey-glide-ruby.git
cd valkey-glide-ruby
# (already cloned? initialize the submodule)
git submodule update --init --recursive

# Install gems
bin/setup

# Build the native FFI library (release mode)
rake native:build
```

Verify the client loads:

```bash
bundle exec ruby -e 'require "valkey"; puts Valkey::VERSION'
```

## Running Tests

Tests use **Minitest**, split into `rake test:unit` (`test/unit/`, no server needed),
`rake test:standalone` (`test/integration/standalone/` + `test/integration/valkey/`),
and `rake test:cluster` (`test/integration/cluster/`).

Start test servers with the submodule's `cluster_manager.py`. It's the same tool
CI uses, so ports and topology match. Only fall back to a manual `valkey-server`
or `docker run` when a scenario can't be produced with `cluster_manager.py`.

```bash
# Standalone server on :6379 (used by test:standalone)
python3 valkey-glide/utils/cluster_manager.py start -r 0 -p 6379 --prefix standalone

# Run the suites
bundle exec rake test              # unit + integration
bundle exec rake test:unit         # unit only (no server needed)
bundle exec rake test:integration  # standalone + cluster
bundle exec rake test:standalone   # standalone only
bundle exec rake test:cluster      # cluster only (nodes auto-started by the suite)

# Stop the standalone server when done
python3 valkey-glide/utils/cluster_manager.py stop --prefix standalone
```

Common environment overrides (defaults in `test/test_helper.rb`): `VALKEY_PORT`
(6379), `VALKEY_SSL_PORT` (6380), `TIMEOUT` (5.0); test database is `15`.

```bash
VALKEY_PORT=6379 TIMEOUT=10 bundle exec rake test:standalone
```

### TLS Tests (optional)

TLS tests need a TLS server plus `TLS_CERT_DIR`. Skip them with `SKIP_TLS_TESTS=true`.

```bash
python3 valkey-glide/utils/cluster_manager.py --tls start -r 0 -p 6380 --prefix tls-standalone
export TLS_CERT_DIR=$(pwd)/valkey-glide/utils/tls_crts
bundle exec rake test:standalone
python3 valkey-glide/utils/cluster_manager.py --tls stop --prefix tls-standalone
```

### Module Tests (optional)

`rake test:modules` (`test/integration/modules/`) runs the valkey-search `FT.*` tests against Docker containers from the `valkey-bundle` image, which ships the Search, JSON, Bloom, and LDAP modules.

CI starts them with the shared `.github/actions/start-valkey-docker` action from the `valkey-glide` submodule, as in the `module-tests` job in `.github/workflows/ci.yml`. The job passes the action the `engine-version` and `image` inputs (`valkey/valkey-bundle:9.2.0`) and sets `SEARCH_MODULE_ARGS: "--emulate-release 1.3.0"` in the step's `env`. The action starts a standalone server (`:6389`) and a 6-node cluster (`:8001`-`8006`) and exports `MODULES_STANDALONE_ENDPOINT` and `MODULES_CLUSTER_ENDPOINTS` for the later steps.

To run the suite locally, start equivalent servers from that image yourself with the Search module's `--emulate-release 1.3.0` argument, then point the suite at them. It needs Docker. On macOS, enable host networking in Docker Desktop (Settings > Resources > Network > "Enable host networking"); without it the containers start but their ports are unreachable.

```bash
export MODULES_STANDALONE_ENDPOINT=127.0.0.1:6389
export MODULES_CLUSTER_ENDPOINTS=127.0.0.1:8001,127.0.0.1:8002,127.0.0.1:8003,127.0.0.1:8004,127.0.0.1:8005,127.0.0.1:8006
bundle exec rake test:modules
```

The suite requires Search 1.3 with `search.emulate-release` 1.3.0. A preflight (`rake test:modules_preflight`, run automatically by `test:modules`) checks every server once and aborts before any test if either is older.

### Ruby Polyglot

After an RC1 tag push publishes the gem and both gem smoke-test jobs pass, CD starts Polyglot for that exact tag. Later RC tag pushes skip Polyglot. A manual CD publication can also start it for a later RC when you select the matching tag as the workflow ref. Stable releases and unpublished CD builds skip Polyglot.

Run the **Ruby Polyglot** workflow to check access to the internal test suite. The default uses a Lambda dry run. To start the full suite, select **Start the full suite** and enter the exact Ruby GLIDE tag. For example, this command starts the suite for `v1.2.0-rc1`.

```bash
gh workflow run polyglot.yml --ref main -f start_tests=true -f tag=v1.2.0-rc1
```

`--ref` selects the workflow revision and `tag` selects the client version under test. The job summary shows the run UUID once the build is accepted. Each start requests a new build.

### AppSec review

CD starts a full AppSec review in the same cases as Polyglot: after an RC1 tag push publishes the gem and both gem smoke-test jobs pass, or after a manual CD publication of a later RC from its tag. The review covers the tagged commit.

Run the **AppSec Review** workflow to start an automated security review of the commit at the selected branch or tag. By default it is a dry run that only checks access. To start a review, clear **Only check access** and pick a mode: `smoke` checks the pipeline in about two minutes, and `swarm` runs the full review. For example, this command starts a full review of `main`.

```bash
gh workflow run appsec.yml --ref main -f dry_run=false -f mode=swarm
```

`--ref` selects the commit under review, so the branch or tag must contain this workflow. Other workflows in this repository can call it with `dry_run: false`. The job summary shows only the run ID, for tracking. Review results stay internal and are not posted to GitHub. Each start requests a new review.

## RuboCop

```bash
bundle exec rubocop        # lint (must pass before committing)
bundle exec rubocop -A     # auto-correct safe offenses
```

Config: `.rubocop.yml`, `.rubocop_todo.yml`.
