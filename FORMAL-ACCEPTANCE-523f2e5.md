# M4 formal acceptance gate (2026-11-30)

`M4_TARGET_TIMEOUT=14400 make m4-accept` on `main`
`523f2e5c610fb9eef251af7c302af41a028786ab` (tree
`6feae54ba56831cbaf00e185b83f865f2cf2b511`), in a clean, isolated worktree
with the pinned sources. This revision contains the maintainer's R5 record
(`docs/evidence/M4/R5-MAINTAINER-RECORD.md`, reviewed commit
`d63489884e7cb05284b5c05f3c7915b318133b8e`).

**Result: exit 0.** 37 of 37 declared checks PASS, none skipped, including
the per-prefix protocol (26 scenarios, 947 boots). SCENARIO_PARITY PASS;
GAMEPLAY_RELIABILITY PASS (36 of 36 branches, baseline v3); PLAYABLE PASS;
FULL_COMPLETION PASS; M4_ACCEPTED PASS. Tracked tree clean before and after.

Files: `run.sh` (the exact script), `status`, `provenance.txt` and
`provenance-after.txt` (commit, tree, cleanliness, tool versions, `mdli`
SHA-256, source lock, upstream checkout state), `m4-accept.log` (console),
`m4-accept-artifacts/m4-check.json` (the report) and
`m4-accept-artifacts/logs/` (one log per target).

Configuration: Racket 7.9 BC, Python 3.12.2, GNU Make 4.3, Linux x86-64;
MIT Zork `d94501340842e006791fce0757dc0043b8ec8916`; mdlzork
`bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`; `mdli` SHA-256
`6df359f676862b3468790fcd91448ccd66aa4e124bf9301bf221dd216a28b789`;
`PLTCOLLECTS=":<checkout>"`, `TMPDIR=/tmp`; boot clock 250776000 UTC.
Paths in the logs are those of the machine that ran them.

Reproduce: check out `523f2e5`, then follow the steps in the README of
`m4-acceptance-evidence-2026-11-29.tar.gz` on this branch; `make m4-accept`
is expected to exit 0 on this revision.
