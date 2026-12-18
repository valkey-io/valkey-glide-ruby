# Bug-bash scripts

Use these files to prepare a disposable Valkey fixture, run probes against an installed GLIDE Ruby gem, and collect evidence for the report.

| File | When to use it |
| --- | --- |
| [build-image.sh](build-image.sh) | Build the `nightly-bug-bash` image from a supplied `.gem`. Pass the gem path first, followed by any Docker build options. |
| [Dockerfile](Dockerfile) | Defines the fixture that the builder uses. It starts from Valkey 9.2, installs Ruby and the supplied gem, and installs the GLIDE `cluster_manager.py` utility and probe entrypoint. |
| [run-ruby.py](run-ruby.py) | Run a `.rb` probe from the working directory's `probes/` folder. It starts a fresh container and writes the exact source and the result under a new probe ID. GitHub Actions exposes it to Claude as `./run-ruby`. |
| [run-probe.sh](run-probe.sh) | Runs inside the container. It starts standalone Valkey on `127.0.0.1:6379`, executes the Ruby source from stdin with a timeout, and cleans up the server on exit. |
| [public_api.rb](public_api.rb) | Generate searchable Markdown from the checkout's public YARD docs. Run it from the checkout used to build the test gem. |
| [issue.sh](issue.sh) | Reads the tracking issue for run context or updates its rolling bot comment when publishing is enabled. It uses `gh` and `jq`. |

## Build and run a probe

Use Docker, Python 3, and a GLIDE gem with a Linux native library for the container architecture. Run these commands from the repository root after the fixture setup is approved.

```bash
scripts="$PWD/.agents/skills/bug-bash/scripts"
bash "$scripts/build-image.sh" /path/to/valkey-glide-rb.gem

work=$(mktemp -d)
mkdir -p "$work/probes" "$work/results"
cat > "$work/probes/ping.rb" <<'RUBY'
require "valkey"

client = Valkey.new(host: "127.0.0.1", port: 6379)
puts client.ping
client.close
RUBY

(
  cd "$work"
  BUG_BASH_RESULTS="$work/results" python3 "$scripts/run-ruby.py" probes/ping.rb
)
printf '%s\n' "$work/results"
```

Read the `exit`, `stdout`, and `stderr` fields of the returned JSON. The results directory keeps `probe-<id>.rb` and `probe-<id>.json` with the exact source and full output. Cite that ID in the report. Running the same file again gives it a fresh Valkey server and a new ID.

## Read API docs or issue history

With the repository's bundle installed, run `bundle exec ruby "$scripts/public_api.rb" > "$work/public-api.md"` from the repository root. The generated file describes the public methods and their documented arguments, returns, and errors.

The workflow sets `GITHUB_REPOSITORY` and `TRACKING_ISSUE` and calls `bash "$scripts/issue.sh" read` with issue-read credentials. It stages the result as `prior-runs.md` for Claude. The separate publish job runs `bash "$scripts/issue.sh" publish nightly-results/report.md` with issue-write credentials and uses `GITHUB_SERVER_URL` and `GITHUB_RUN_ID` for the run link.
