# AGENTS.md

Rules for coding agents working in this repository (Codex reads this file; Claude reads CLAUDE.md and `~/CLAUDE.md`, which say the same).

- Every change goes through a branch and a PR. Don't open several PRs for alternative attempts at the same task; close what will not be merged.
- No twins: when rewriting or porting code, delete the old version in the same PR.
- The repo is public: never commit secrets (`.env`, `settings.env`, `upsd.pw`), the Zima's address or its user. A secret that reached git history is revoked first; rewriting history comes second.
- README.md (English) and README.ru.md change together. Record each change in `CHANGELOG.md`.
- When the project gains a bot, API key, server, DNS record or hosted project, add it to the outside-the-repo table in the READMEs.
- Project-specific facts, traps and how to drive the Zima: `CLAUDE.md`.
