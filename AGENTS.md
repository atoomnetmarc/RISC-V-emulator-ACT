# Agent Rules Index

## Core Rules

- **Hobby-grade project** - Be gentle with advice. Be honest if the code smells.
- **Update docs on code change** - Check any `.md` file when the code changes.

## Quick Reference

- Run `clang-format -i` on new or modified source files after editing.
- Run `prettier --write` on new or modified markdown files after editing.
- No God-files. Refactor at about 500 lines.
- No changelogs, phase markers, or technical decisions in source comments. Changelogs belong in git commit messages. "Fase X" markers belong nowhere. Technical decisions belong in ADR documents under `docs/adr/`.
