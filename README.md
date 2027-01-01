# Bloodyfixer

Bloodyfixer fixes GitHub issues, on your own machine or in GitHub Actions.

- **On your machine:** `bloodyfixer local ISSUE_LINK` leaves a reviewed fix on a branch. See [Run it on your machine](#run-it-on-your-machine).
- **In GitHub Actions:** label an issue `autofix` and get a draft pull request.

Bloodyfixer reproduces the problem, fixes it, has a second agent check the fix, and opens a draft pull request. If it can't, it says why on the issue.

It uses your own Claude or OpenRouter account. There is no server, and only your model provider sees your code. With OpenRouter, that can be one of several companies that host the model.

> **Early version.** Bloodyfixer is written in [Blood](https://blood-lang.org), a pre-alpha language. Bloodyfixer uses it only for its own decisions: all network traffic goes through `git`, `gh` and Claude Code.

## Run it on your machine

You need macOS or Linux, `git`, `gh` (signed in), [Claude Code](https://code.claude.com) 2.1.358 or later, and an [OpenRouter key](https://openrouter.ai/settings/keys) in `OPENROUTER_API_KEY`. On Linux, also install `bubblewrap` and `socat`.

Inside a clone of the issue's repository:

```sh
bloodyfixer local https://github.com/OWNER/REPO/issues/123
```

It works in copies, never in your working tree. An approved fix ends up on a new branch, `bloodyfixer/issue-123`. Nothing is pushed unless you ask. Ctrl+C stops the run and everything it started.

| Option | What it does |
|---|---|
| `--setup "COMMANDS"` | Prepares the project once, such as `--setup "cargo build"`. The result is kept for the next run on the same commit. |
| `--check "COMMANDS"` | Commands that every fix must pass, such as `--check "npm run lint && npm test"`. See [Your own checks](#your-own-checks). |
| `--model MODEL` | Default: `deepseek/deepseek-v4.1-flash-1214`. A name with a slash runs through OpenRouter. Any other, such as `opus`, needs `ANTHROPIC_API_KEY` or `CLAUDE_CODE_OAUTH_TOKEN`. |
| `--publish` | Pushes the branch and opens a draft pull request as you. |
| `--base COMMIT` | Starts from this commit instead of the latest default branch. |

**Only use it on issues you have read.** The agent runs as you. Claude Code's sandbox limits what its commands can write and which hosts they reach, but there is no separate user or machine as there is in GitHub Actions.

## Set up GitHub Actions

1. Add a repository secret for Claude. Either is enough:
   - `ANTHROPIC_API_KEY`: an API key made only for this, with a spending limit.
   - `CLAUDE_CODE_OAUTH_TOKEN`: from `claude setup-token`, to use your Claude subscription. Runs count towards its limits.
   - `OPENROUTER_API_KEY`: for a model that runs through OpenRouter. Set `model` too, as shown below.
2. In **Settings > Actions > General**, turn on **Allow GitHub Actions to create and approve pull requests**.
3. Create a label named `autofix`.
4. Add `.github/workflows/bloodyfixer.yml`:

```yaml
name: bloodyfixer
on:
  issues:
    types: [labeled]
jobs:
  bloodyfixer:
    if: github.event.label.name == 'autofix'
    permissions:
      contents: write
      pull-requests: write
      issues: write
    uses: JesseVent/bloodyfixer/.github/workflows/bloodyfixer.yml@v0
    secrets:
      anthropic_api_key: ${{ secrets.ANTHROPIC_API_KEY }}
      claude_code_oauth_token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
      openrouter_api_key: ${{ secrets.OPENROUTER_API_KEY }}
```

Four settings can go under `with:`. `model` is the model for both agents (default `opus`); one with a slash in its name, such as `deepseek/deepseek-v4.1-flash-1214`, runs through OpenRouter. `max_budget_usd` is the most one agent call may spend (default `3`). Claude Code counts models that it has no price for at about Opus prices, so for a cheap OpenRouter model the cap stops far below that amount. Set a limit on the OpenRouter key as well. A run makes two to four calls. `check` holds commands that [every fix must pass](#your-own-checks). `setup` holds commands that prepare your project:

```yaml
    with:
      setup: |
        rustup toolchain install
        cargo build
      check: cargo clippy -- -D warnings && cargo test
```

The setup commands run before each agent starts, as the agent's user, with full internet access. Install toolchains here, because the agent itself can only reach package registries. Building here also saves the agent time. The machine has about 15 GB of free disk space.

## What happens in a run

| Job | Runs an agent | Can write to the repository |
|---|---|---|
| `fix` | yes | no |
| `verify` | yes, a new one on a new machine | no |
| `publish` | no | yes |
| `report` | no | issue comments only |

The agents, and any of your code they run, work as a separate user on the machine. That user has no `sudo` and can't change the verdict or anything else Bloodyfixer relies on. Commands also run in Claude Code's sandbox, which reaches package registries (npm, PyPI, crates.io, Go, RubyGems, Maven) and no other hosts.

If the verifier asks for changes, there is one more round of `fix` and `verify`. Each problem it reports must show the command it ran and what that printed. One without is marked as unproven, and the fixer checks every point before it acts. Suspicions the verifier could not check are listed separately and don't block the fix.

Where the right answer depends on other software, both agents are told to run it rather than remember it. For PostgreSQL they can use [PGlite](https://pglite.dev), the real server as an npm package, so no database has to be set up.

A change is refused if it touches CI, git, agent or build configuration, adds a binary, symlink or submodule, or adds a URL to another host. `publish` checks this again itself, and only publishes the exact commit the verifier approved.

### Your own checks

With `check` set, Bloodyfixer runs those commands on each fix before the review. If they fail, the fixer gets the output and one more try, and no reviewer is paid for. A fix that still fails is never published.

- They must already pass without the fix, or every fix is refused.
- They have no internet access, so install what they need in `setup`. On a Mac they can reach services on your own machine, as the agent can.
- They can write only to a throwaway copy of the project and to package caches (`~/.npm`, `~/.cache`, `~/.cargo`, `~/go`). On Linux, `~/.cargo` and `~/go` are read-only unless everything in them that must be protected already exists.
- They stop after 15 minutes, which counts as a failure.

## Read the issue before you label it

The agent process holds your Claude key or token while it works. The sandbox keeps commands away from it and from most of the internet, but that is a barrier, not a guarantee: package registries accept uploads too. An issue written to trick the agents could still try. Bloodyfixer uses the issue text as it was when you added the label, so **what you read is what the agents get**. Hidden HTML comments count too: check the issue's source if you don't know its author.

## Limits

- Pull requests opened by Actions don't start your other workflows. Close and reopen the pull request to run your CI.
- Bloodyfixer reads the issue's title and description, not its comments.
- The machine is GitHub's `ubuntu-24.04` image. The agent can install what your project needs, but not with `sudo`: no `apt` packages, no Docker, and nothing from hosts outside the list above.
- An issue that only you can decide on, or that can't be reproduced, is declined.

## Benchmarks

Two bugs that [Turso](https://github.com/tursodatabase/turso) had already fixed. Each run started from the commit before the fix, so the answer was not in the repository. Afterwards, a separate step with no agent ran the tests that Turso merged with its own fix.

- [#13242](https://github.com/tursodatabase/turso/issues/13242): `zeroblob()` gets the size wrong. The issue names the cause.
- [#12553](https://github.com/tursodatabase/turso/issues/12553): `SELECT *` loses a column. The cause has to be found.

| Bug | Model | Where | Fix | Review | Turso's tests for the fix |
|---|---|---|---|---|---|
| #13242 | DeepSeek V4.1 Flash | Mac | 2 min 46 s | 4 min 0 s | 804 of 804 |
| #13242 | Kimi K3.2 Flash | Mac | 3 min 8 s | 3 min 47 s | 804 of 804 |
| #13242 | Claude Opus | GitHub | 9 min 38 s | 13 min 42 s | 804 of 804 |
| #12553 | DeepSeek V4.1 Flash | Mac | 3 min 17 s | 5 min 13 s | 15 of 15 |
| #12553 | DeepSeek V4.1 Flash, second run | Mac | 12 min 13 s | 9 min 2 s | 15 of 15 |
| #12553 | Kimi K3.2 Flash | Mac | 9 min 1 s | 6 min 46 s, asked for changes | 15 of 15 |
| #12553 | Claude Opus | GitHub | 28 min 6 s | 35 min 6 s | 15 of 15 |

Before the fixes, 8 of the 804 tests and all 15 of the 15 failed. None of the fixes broke Turso's SQL suite of more than 20,000 tests.

The Mac runs without that second one cost 19 cents on OpenRouter in total, including two small trial runs and some interrupted reviews.

**How to read this**

- It is two bugs, with one or two runs each. It shows that the approach works, not which model is best.
- The Mac and GitHub times can't be compared directly. The Mac is an M4 with 10 cores and reuses one build, which took under 2 minutes and is not counted. GitHub's times are for its small standard machine and include about 4 minutes of building in each step.
- Times vary a lot: the same model took almost four times as long to fix #12553 the second time.
- Kimi's review found a wrong number in the pull request text, not a fault in the code.
- Turso's own fix for #12553 changed two places. DeepSeek changed both, in both runs. Kimi and Opus changed one. No test covers the second.

## Size

Bloodyfixer began as a smaller take on a TypeScript autofixer that runs as a service.

| | Bloodyfixer | The TypeScript autofixer |
|---|---|---|
| Code, without tests | 1,321 lines in 8 files | 50,813 lines in 162 files |
| Tests | 962 lines | 34,743 lines |
| Packages it depends on directly | 0 | 42 |
| What it runs on | one program of about 0.8 MB | a server, a database, Docker and a dashboard |

Both also need `git` and Claude Code. The comparison is not like for like: the TypeScript one does much more. It picks issues itself, reviews other people's pull requests, and keeps its own going by fixing CI failures and conflicts. Bloodyfixer stops at a draft pull request.

## Develop

Install Blood 0.0.28, then:

```sh
blood check && blood test && blood lint --dead
blood build -o /tmp/bloodyfixer && tests/e2e.sh /tmp/bloodyfixer
```

To release:

1. Set the version in `package.blood` in a pull request of its own, and merge it. A squash merge copies `[skip ci]` from a branch's test commits into its message, and then GitHub starts no release for a tag on that commit.
2. Push a tag such as `v0.2.1` on that commit. The release job builds the binary and prints its SHA-256.
3. Put the version and hash in `.github/workflows/bloodyfixer.yml`, and merge that to `main`.
4. Move the `v0` tag to that commit. Users follow `v0`, because the workflow at `v0.2.1` itself was written before its binary existed and holds the previous hash.

## License

[MIT](LICENSE)
