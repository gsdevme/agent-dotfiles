#!/usr/bin/env bats
#
# Which tool calls the pull request review hook acts on. Every run is in
# dry-run mode, so no test can start a review.

setup() {
  repo_root=$(CDPATH= cd -- "$BATS_TEST_DIRNAME/.." && pwd -P)
  hook="$repo_root/hooks/review-new-pr.sh"
  test_root=$(mktemp -d "${TMPDIR:-/tmp}/review-new-pr-test.XXXXXX")
  work_repo="$test_root/widgets"

  unset REVIEW_NEW_PR_CHILD REVIEW_NEW_PR_DISABLE
  unset REVIEW_NEW_PR_LEVEL REVIEW_NEW_PR_MODEL REVIEW_NEW_PR_EFFORT
  export REVIEW_NEW_PR_DRY_RUN=1
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

  git init --quiet "$work_repo"
  git -C "$work_repo" remote add origin git@github.com:acme/widgets.git
}

teardown() {
  rm -rf "$test_root"
}

# Runs the hook for tool $1, called with command $2, that printed $3.
run_hook() {
  payload=$(jq -cn --arg tool "$1" --arg command "$2" --arg stdout "$3" --arg cwd "$work_repo" \
    '{tool_name: $tool, cwd: $cwd, tool_input: {command: $command}, tool_response: {stdout: $stdout}}')
  run "$hook" <<<"$payload"
}

assert_reviews_pull_request_7() {
  [ "$status" -eq 0 ]
  grep -qF 'would review acme/widgets (#7) from ' <<<"$output"
  grep -qF '/code-review medium 7 --comment' <<<"$output"
}

assert_silent() {
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "gh pr create is reviewed when origin is an ssh URL" {
  run_hook Bash 'gh pr create --fill' $'https://github.com/acme/widgets/pull/7\n'

  assert_reviews_pull_request_7
}

@test "gh pr create is reviewed when origin is an https URL" {
  for origin in https://github.com/acme/widgets.git https://github.com/Acme/Widgets; do
    git -C "$work_repo" remote set-url origin "$origin"

    run_hook Bash 'git push && gh pr create --fill' $'https://github.com/acme/widgets/pull/7\n'

    assert_reviews_pull_request_7
  done
}

@test "gh pr create is reviewed when origin names its host another way" {
  for origin in git@github-work:acme/widgets.git \
    ssh://git@ssh.github.com:443/acme/widgets.git \
    https://github.com/acme/widgets/; do
    git -C "$work_repo" remote set-url origin "$origin"

    run_hook Bash 'gh pr create --fill' $'https://github.com/acme/widgets/pull/7\n'

    assert_reviews_pull_request_7
  done
}

@test "a GitHub MCP create_pull_request is reviewed" {
  payload=$(jq -cn --arg cwd "$work_repo" '{
    tool_name: "mcp__x__create_pull_request",
    cwd: $cwd,
    tool_input: {owner: "acme", repo: "widgets"},
    tool_response: [{type: "text", text: "{\"url\":\"https://github.com/acme/widgets/pull/7\"}"}]
  }')

  run "$hook" <<<"$payload"

  assert_reviews_pull_request_7
}

@test "the level, model and effort come from the environment" {
  export REVIEW_NEW_PR_LEVEL=low REVIEW_NEW_PR_MODEL=some-model REVIEW_NEW_PR_EFFORT=max

  run_hook Bash 'gh pr create' 'https://github.com/acme/widgets/pull/7'

  [ "$status" -eq 0 ]
  grep -qF '/code-review low 7 --comment, model some-model, effort max' <<<"$output"
}

@test "other gh commands are ignored" {
  run_hook Bash 'gh pr view 7' 'https://github.com/acme/widgets/pull/7'

  assert_silent
}

@test "other tools are ignored" {
  run_hook mcp__x__get_pull_request 'gh pr create' 'https://github.com/acme/widgets/pull/7'

  assert_silent
}

@test "a pull request on another repository is ignored" {
  run_hook Bash 'gh pr create' 'https://github.com/acme/gadgets/pull/7'

  assert_silent
}

@test "output without a pull request URL is ignored" {
  run_hook Bash 'gh pr create' 'pull request create failed'

  assert_silent
}

@test "a review session does not start another review" {
  export REVIEW_NEW_PR_CHILD=1

  run_hook Bash 'gh pr create' 'https://github.com/acme/widgets/pull/7'

  assert_silent
}

@test "the hook can be disabled" {
  export REVIEW_NEW_PR_DISABLE=1

  run_hook Bash 'gh pr create' 'https://github.com/acme/widgets/pull/7'

  assert_silent
}
