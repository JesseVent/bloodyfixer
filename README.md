# Mender

Label a GitHub issue `autofix`. Mender reproduces the problem, fixes it, has a second agent check the fix, and opens a draft pull request. If it can't, it says why on the issue.

It runs in your own GitHub Actions, with your own Anthropic API key. There is no server, and nobody else sees your code.

> **Early version.** Mender is written in [Blood](https://blood-lang.org), a pre-alpha language. Mender uses it only for its own decisions: all network traffic goes through `git`, `gh` and Claude Code.

## Set up

1. Add an Anthropic API key as a repository secret named `ANTHROPIC_API_KEY`. Use a key made only for this, with a spending limit.
2. In **Settings > Actions > General**, turn on **Allow GitHub Actions to create and approve pull requests**.
3. Create a label named `autofix`.
4. Add `.github/workflows/mender.yml`:

```yaml
name: mender
on:
  issues:
    types: [labeled]
jobs:
  mender:
    if: github.event.label.name == 'autofix'
    permissions:
      contents: write
      pull-requests: write
      issues: write
    uses: JesseVent/mender/.github/workflows/mender.yml@v0.1.0
    secrets:
      anthropic_api_key: ${{ secrets.ANTHROPIC_API_KEY }}
```

Two settings can go under `with:`. `model` is the Claude model (default `opus`). `max_budget_usd` is the most one agent call may spend (default `3`). A run makes two to four calls.

## What happens in a run

| Job | Runs an agent | Can write to the repository |
|---|---|---|
| `fix` | yes | no |
| `verify` | yes, a new one on a new machine | no |
| `publish` | no | yes |
| `report` | no | issue comments only |

If the verifier asks for changes, there is one more round of `fix` and `verify`.

A change is refused if it touches CI, git, agent or build configuration, adds a binary, symlink or submodule, or adds a URL to another host. `publish` checks this again itself, and only publishes the exact commit the verifier approved.

## Read the issue before you label it

The agents have internet access and your API key while they work. An issue written to trick them could try to send that key somewhere. Mender uses the issue text as it was when you added the label, so **what you read is what the agents get**. Hidden HTML comments count too: check the issue's source if you don't know its author.

## Limits

- Pull requests opened by Actions don't start your other workflows. Close and reopen the pull request to run your CI.
- Mender reads the issue's title and description, not its comments.
- The machine is GitHub's `ubuntu-24.04` image. The agent installs what your project needs.
- An issue that only you can decide on, or that can't be reproduced, is declined.

## Develop

Install Blood 0.0.28, then:

```sh
blood check && blood test && blood lint
blood build -o /tmp/mender && tests/e2e.sh /tmp/mender
```

To release, push a `v*` tag. The release job builds the binary and prints its SHA-256. Put the version and hash in `.github/workflows/mender.yml`.
