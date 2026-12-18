#!/usr/bin/env bash
set -euo pipefail

mode=$1
number=${TRACKING_ISSUE:-}
if [[ "$mode" == read && -z "$number" ]]; then
  exit 0
fi
if [[ ! "$number" =~ ^[1-9][0-9]*$ ]]; then
  echo 'NIGHTLY_BUG_BASH_ISSUE must be a GitHub issue number.' >&2
  exit 1
fi

marker='<!-- nightly-bug-bash-state -->'
issue="repos/$GITHUB_REPOSITORY/issues/$number"
comment=$(gh api --paginate --slurp "$issue/comments?per_page=100" |
  jq -c --arg marker "$marker" '[.[][] | select(
    .user.login == "github-actions[bot]" and ((.body // "") | startswith($marker))
  )] | last // {}')

if [[ "$mode" == read ]]; then
  gh api "$issue" --jq '.body // ""'
  printf '\n'
  jq -r '.body // empty' <<< "$comment"
  exit 0
fi

id=$(jq -r '.id // empty' <<< "$comment")
method=POST
endpoint="$issue/comments"
if [[ -n "$id" ]]; then
  method=PATCH
  endpoint="repos/$GITHUB_REPOSITORY/issues/comments/$id"
fi

{
  printf '%s\n\n' "$marker"
  printf '[Actions run and probe artifacts](%s/%s/actions/runs/%s)\n\n' \
    "$GITHUB_SERVER_URL" "$GITHUB_REPOSITORY" "$GITHUB_RUN_ID"
  cat "$2"
} | jq -Rs '{body: .}' | gh api --method "$method" --input - --silent "$endpoint"
