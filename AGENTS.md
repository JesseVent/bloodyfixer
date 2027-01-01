# Bloodyfixer

A GitHub Action, written in Blood 0.0.28 (pre-alpha, pinned), that fixes labelled issues and opens draft PRs.

- Run `blood check`, `blood test` and `blood lint --dead` after edits. CI runs all three. `blood guide` explains the syntax; `blood map --sig 'std.*<word>*'` finds library functions.
- Blood code makes no network calls and does no cryptography. `git`, `gh` and `claude` do that, always run with an argument list, never a shell string.
- The write token exists only in the `publish` job, which runs no agent and no repository code.
- A crash, timeout or spent budget is reported as a failure, never as a decline.
- Anything the gate can't parse is a failure, not a pass.

## Rules and what enforces them

Each rule is here because its mistake was made at least twice. When you are corrected, add the rule with a check that fails without it. Drop a rule once its mistake can't happen.

| Rule | Enforced by |
|---|---|
| Trusted code never uses what an agent or a setup can write: files, git configuration, or programs on `PATH`. A new file that this program reads back goes in `cache_dir()`. | `tests/boundaries.sh`, `tests/setup_step.sh`, `tests/setup_leftovers.sh`, `tests/planted_settings.sh`, `tests/after_setup.sh`, `tests/sudo_paths.sh`, `tests/path_order.sh`, `tests/hostile.sh`, `tests/isolation.sh` |
| An agent never starts from files that the gate refused, on a retry either. | `tests/boundaries.sh` |
| git starts nothing in the background. Run it through `git()`, and add settings to `QUIET_GIT`. | `tests/boundaries.sh` |
| What the agents are told is refused is what the gate refuses. Both come from `refused_files()`. | One list, so they can't differ |
| A review finding shows the command that was run and what it printed. | `is_proven()` marks one that doesn't; `src/evidence_tests.blood` |
| Fix or answer every review comment before merging. | Nothing: check for open comments yourself. The GitHub setting that blocks merging was considered and turned down |
