# Bloodyfixer

A GitHub Action, written in Blood 0.0.28 (pre-alpha, pinned), that fixes labelled issues and opens draft PRs.

- Run `blood check`, `blood test` and `blood lint` after edits. `blood guide` explains the syntax; `blood map --sig 'std.*<word>*'` finds library functions.
- Blood code makes no network calls and does no cryptography. `git`, `gh` and `claude` do that, always run with an argument list, never a shell string.
- The write token exists only in the `publish` job, which runs no agent and no repository code.
- A crash, timeout or spent budget is reported as a failure, never as a decline.
- Anything the gate can't parse is a failure, not a pass.
