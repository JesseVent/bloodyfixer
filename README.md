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
    uses: JesseVent/bloodyfixer/.github/workflows/bloodyfixer.yml@v0.2.0
    secrets:
      anthropic_api_key: ${{ secrets.ANTHROPIC_API_KEY }}
      claude_code_oauth_token: ${{ secrets.CLAUDE_CODE_OAUTH_TOKEN }}
      openrouter_api_key: ${{ secrets.OPENROUTER_API_KEY }}
```

Three settings can go under `with:`. `model` is the model for both agents (default `opus`); one with a slash in its name, such as `deepseek/deepseek-v4.1-flash-1214`, runs through OpenRouter. `max_budget_usd` is the most one agent call may spend (default `3`). Claude Code counts models that it has no price for at about Opus prices, so for a cheap OpenRouter model the cap stops far below that amount. Set a limit on the OpenRouter key as well. A run makes two to four calls. `setup` holds commands that prepare your project:

```yaml
    with:
      setup: |
        rustup toolchain install
        cargo build
```

They run before each agent starts, as the agent's user, with full internet access. Install toolchains here, because the agent itself can only reach package registries. Building here also saves the agent time. The machine has about 15 GB of free disk space.

## What happens in a run

| Job | Runs an agent | Can write to the repository |
|---|---|---|
| `fix` | yes | no |
| `verify` | yes, a new one on a new machine | no |
| `publish` | no | yes |
| `report` | no | issue comments only |

The agents, and any of your code they run, work as a separate user on the machine. That user has no `sudo` and can't change the verdict or anything else Bloodyfixer relies on. Commands also run in Claude Code's sandbox, which reaches package registries (npm, PyPI, crates.io, Go, RubyGems, Maven) and no other hosts.

If the verifier asks for changes, there is one more round of `fix` and `verify`.

A change is refused if it touches CI, git, agent or build configuration, adds a binary, symlink or submodule, or adds a URL to another host. `publish` checks this again itself, and only publishes the exact commit the verifier approved.

## Read the issue before you label it

The agent process holds your Claude key or token while it works. The sandbox keeps commands away from it and from most of the internet, but that is a barrier, not a guarantee: package registries accept uploads too. An issue written to trick the agents could still try. Bloodyfixer uses the issue text as it was when you added the label, so **what you read is what the agents get**. Hidden HTML comments count too: check the issue's source if you don't know its author.

## Limits

- Pull requests opened by Actions don't start your other workflows. Close and reopen the pull request to run your CI.
- Bloodyfixer reads the issue's title and description, not its comments.
- The machine is GitHub's `ubuntu-24.04` image. The agent can install what your project needs, but not with `sudo`: no `apt` packages, no Docker, and nothing from hosts outside the list above.
- An issue that only you can decide on, or that can't be reproduced, is declined.

## Develop

Install Blood 0.0.28, then:

```sh
blood check && blood test && blood lint
blood build -o /tmp/bloodyfixer && tests/e2e.sh /tmp/bloodyfixer
```

To release, push a `v*` tag. The release job builds the binary and prints its SHA-256. Put the version and hash in `.github/workflows/bloodyfixer.yml`.
