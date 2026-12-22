# agent-dotfiles

Portable preferences shared by Claude Code and Codex. The topic files in this
repository are the canonical source; `make apply` renders the configuration
for both agents. It also registers a Claude Code hook that reviews each pull
request a session opens.

## Prerequisites

- POSIX shell, `make`, and standard Unix tools.
- [`jq`](https://jqlang.org/), which `make apply` uses to merge the hook into
  Claude Code's settings, and the hook uses to read its input. On macOS,
  install it with `brew install jq` if it is not already present.
- Bats Core 1.5 or newer for `make test`. On macOS, install it with
  `brew install bats-core`; on other platforms, use the installation guidance
  at <https://github.com/bats-core/bats-core>.

## Commands

```sh
make apply
make test
```

`make apply` checks all topic files, renders both generated documents, checks
for conflicts, merges the hook into Claude Code's settings, and installs each
regular file atomically. It uses the current
home directory by default. `DEST_HOME`, `AGENTS_FILE`, and `TOPIC_FILES` can be
overridden when applying to another location or testing.

`make test` runs the Bats integration suite. Tests use temporary destinations
and do not modify the real Claude Code or Codex configuration.

## Installed layout

The repository keeps topics as separate files and the Makefile's ordered
`TOPIC_FILES` list controls their order:

```
<repository>/
├── models.md
├── commits.md
├── task-starting.md
├── planning.md
├── code-comments.md
├── browser-qa.md
└── hooks/
    └── review-new-pr.sh

$HOME/.claude/CLAUDE.md
└── @<absolute repository path>/<topic>.md

$HOME/.claude/settings.json
└── one PostToolUse entry running <absolute repository path>/hooks/review-new-pr.sh

<repository>/.agents/AGENTS.md
└── concatenated topics (generated and ignored by Git)

$HOME/.codex/AGENTS.md
└── absolute symlink to <repository>/.agents/AGENTS.md
```

Claude Code reads the absolute `@`-imports in `$HOME/.claude/CLAUDE.md`.
Codex does not support those imports, so its generated `.agents/AGENTS.md`
contains the topic files concatenated in `TOPIC_FILES` order. The Codex
configuration is an absolute symlink to that generated file.

The hook is likewise registered by its absolute path in this repository;
nothing is copied into `$HOME/.claude/hooks`. Moving the repository, or
checking out a revision without the script, breaks the hook until the script
is back or `make apply` is run again from the new location.

## Ownership and conflicts

Every generated document starts with this exact first line:

```markdown
<!-- managed-by: agent-dotfiles -->
```

A regular destination is managed only when that marker is its first line.
Managed files refresh without prompting. A marker later in the file does not
establish ownership.

An existing unmanaged regular file, or a Codex symlink that does not already
point to the configured `AGENTS_FILE`, is shown with a unified diff and a
`Replace unmanaged ...? [y/N]` prompt. Only `y` or `Y` approves replacement;
`n`, any other answer, or end-of-file aborts before installation, leaving all
destinations unchanged. Directories and other unsupported destination types
are rejected. For a broken Codex symlink, `make apply` prints its raw symlink
target and compares the desired file with `/dev/null` before prompting.

`$HOME/.claude/settings.json` is the exception: it stays the user's own file,
and `make apply` owns a single entry in it. A `PostToolUse` hook belongs to
this repository when its command ends in `/review-new-pr.sh`, in any
directory. Each apply removes those hooks, and a matcher group left empty by
that, then adds the current entry, without prompting. Every other setting and
hook is kept, though `jq` may reformat the file, and so are the file's
permissions. A missing file is created with only the hook, readable by the
user alone. If `jq` is missing, or the file is a symlink or not a valid JSON
object, `make apply` aborts before installation, leaving all destinations
unchanged.

## Pull request review hook

`hooks/review-new-pr.sh` runs after a Claude Code session opens a pull request
with `gh pr create` or a GitHub MCP server's `create_pull_request` tool. It
starts a second, headless Claude Code session in the background, which runs
`/code-review` on the pull request in a temporary Git worktree and removes the
worktree afterwards. Only pull requests on the session's own `origin`
repository are reviewed.

- Findings are posted as inline comments on the pull request, from the user's
  own GitHub account.
- Each new pull request costs one review's worth of Claude usage.
- A failed review raises a macOS notification. The background review is
  otherwise silent, keeps no log, and on other platforms fails silently too.
- It is for Claude Code only; nothing equivalent is installed for Codex.

The hook needs `jq`, `git`, and `claude` on the `PATH`, and reads these
environment variables:

| Variable | Effect | Default |
|---|---|---|
| `REVIEW_NEW_PR_LEVEL` | `/code-review` level | `medium` |
| `REVIEW_NEW_PR_MODEL` | Model of the review session | `claude-opus-5-5` |
| `REVIEW_NEW_PR_EFFORT` | Reasoning effort of the review session | `high` |
| `REVIEW_NEW_PR_DRY_RUN` | When set, print what would be reviewed and stop | unset |
| `REVIEW_NEW_PR_DISABLE` | When set, do nothing | unset |

To turn the hook off, set `REVIEW_NEW_PR_DISABLE`; an entry removed from
`settings.json` by hand comes back with the next `make apply`.

## Adding a topic

1. Create a readable Markdown file in the repository.
2. Add its filename to `TOPIC_FILES` in the Makefile, in the desired order.
3. Run `make apply` and commit the topic and Makefile changes.

The ordered list drives both Claude's imports and Codex's concatenated output,
so no generated file needs to be edited by hand.

## CI and GitHub Actions billing

GitHub Actions uses standard GitHub-hosted runners for this repository's
Ubuntu and macOS matrix. Public repositories receive free and unlimited use of
standard runners; private repositories use the account's included allowance,
with billing possible after it is exhausted. See [GitHub Actions product
billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions).

## What belongs in here

See [`CLAUDE.md`](./CLAUDE.md): general, portable development practices only,
never work- or job-specific content.
