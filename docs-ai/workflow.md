# Tidemark docs-ai rules

These add Tidemark specifics to the `write-ai-doc` skill.

- Never record credential values; name keys and shapes only.
- Facts about other tools' stores (CC Switch, Claude Code, Codex) carry the tool version and inspection date; those formats change without notice.
- Don't cite untracked or ignored paths such as `.build/` or `tmp/`; write the observed result into the record instead.
- Files under an entry's `historical/` folder are preserved sources; don't edit them.
