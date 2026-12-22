#!/bin/bash
#
# PostToolUse hook: review a pull request as soon as a session opens it.
#
# Fires after a Bash `gh pr create` or a GitHub MCP `create_pull_request`
# that answered with a pull request URL. It then starts a second, headless
# Claude Code session, detached from the one that opened the pull request,
# which runs `/code-review <level> <number> --comment` and posts its findings
# as inline comments on the pull request. Nothing is written to a log.
#
# The review runs in a throwaway git worktree at the pull request's head, so
# it reads exactly what was pushed and never touches the working tree. The
# worktree and the ref it was made from are removed when the review ends.
# The review session runs with every hook off (the project's included), so
# it cannot start a review of its own.
#
# Only a pull request on the repository the session is working in (its
# `origin`) is reviewed; one opened elsewhere is skipped, since there is no
# checkout to make a worktree from.
#
# Settings, from the environment:
#   REVIEW_NEW_PR_LEVEL    the /code-review level (default: medium)
#   REVIEW_NEW_PR_MODEL    the review session's model (default: claude-opus-5-5)
#   REVIEW_NEW_PR_EFFORT   the review session's effort (default: high)
#   REVIEW_NEW_PR_DRY_RUN  when set, print what would be reviewed and stop
#   REVIEW_NEW_PR_DISABLE  when set, do nothing
#
# A review that fails raises a macOS notification; it is otherwise silent.

set -u

LEVEL=${REVIEW_NEW_PR_LEVEL:-medium}
MODEL=${REVIEW_NEW_PR_MODEL:-claude-opus-5-5}
EFFORT=${REVIEW_NEW_PR_EFFORT:-high}

# Runs the review of pull request $2 of the checkout at $1, then cleans up.
run_review() {
  local repo=$1 number=$2
  local ref="refs/claude-review/pr-$number"
  local root tree status=0

  root=$(mktemp -d "${TMPDIR:-/tmp}/claude-pr-review.XXXXXX") || return 1
  tree="$root/$(basename "$repo")"

  git -C "$repo" fetch --quiet origin "+pull/$number/head:$ref" &&
    git -C "$repo" worktree add --quiet --detach "$tree" "$ref" &&
    (
      cd "$tree" &&
        env -u CLAUDE_PROJECT_DIR REVIEW_NEW_PR_CHILD=1 \
          claude -p "/code-review $LEVEL $number --comment" \
          --model "$MODEL" \
          --effort "$EFFORT" \
          --permission-mode auto \
          --settings '{"disableAllHooks":true}'
    ) || status=$?

  git -C "$repo" worktree remove --force "$tree" 2>/dev/null
  git -C "$repo" update-ref -d "$ref" 2>/dev/null
  rm -rf "$root"

  if [ "$status" -ne 0 ]; then
    osascript -e "display notification \"The review of pull request #$number in $(basename "$repo") failed (exit $status).\" with title \"Claude PR review\"" 2>/dev/null
  fi
  return "$status"
}

# Prints "owner/repo", lower-cased, for a GitHub URL: its last two path parts,
# whatever the host is called (an SSH host alias, an ssh:// URL with a port).
github_slug() {
  printf '%s\n' "$1" |
    sed -E 's#/+$##; s#\.git$##; s#^.*[/:]([^/:]+/[^/:]+)$#\1#' |
    tr '[:upper:]' '[:lower:]'
}

if [ "${1:-}" = "--run" ]; then
  run_review "$2" "$3"
  exit $?
fi

[ -n "${REVIEW_NEW_PR_CHILD:-}" ] && exit 0
[ -n "${REVIEW_NEW_PR_DISABLE:-}" ] && exit 0

payload=$(cat)

case "$(jq -r '.tool_name // ""' <<<"$payload")" in
  Bash)
    jq -r '.tool_input.command // ""' <<<"$payload" |
      grep -Eq '(^|[^[:alnum:]_-])gh[[:space:]]+pr[[:space:]]+create([[:space:]]|$)' || exit 0
    ;;
  mcp__*__create_pull_request) ;;
  *) exit 0 ;;
esac

url=$(jq -r '.tool_response | tostring' <<<"$payload" |
  grep -Eo 'https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+' |
  head -n 1)
[ -n "$url" ] || exit 0

number=${url##*/}
slug=$(github_slug "${url%/pull/*}")

cwd=$(jq -r '.cwd // ""' <<<"$payload")
repo=$(git -C "${cwd:-.}" rev-parse --show-toplevel 2>/dev/null) || exit 0
origin=$(git -C "$repo" remote get-url origin 2>/dev/null) || exit 0
[ "$(github_slug "$origin")" = "$slug" ] || exit 0

if [ -n "${REVIEW_NEW_PR_DRY_RUN:-}" ]; then
  printf 'would review %s (#%s) from %s: /code-review %s %s --comment, model %s, effort %s\n' \
    "$slug" "$number" "$repo" "$LEVEL" "$number" "$MODEL" "$EFFORT"
  exit 0
fi

nohup "$0" --run "$repo" "$number" >/dev/null 2>&1 &
disown

jq -cn --arg message "Started a background /code-review $LEVEL of $url; its findings will arrive as comments on the pull request." \
  '{systemMessage: $message}'
exit 0
