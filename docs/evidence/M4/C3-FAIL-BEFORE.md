# C3 game-command persistence: failing-before boundary

Date: 2026-11-28. Local branch `feat/172-game-command-save` is based on the
unmerged C2 host-checkpoint branch (`9320fd2aa07585195e626cfbebd268634cc6c60d`)
and the option A contract commit (`f129b64`). This is a local task record;
it is not mainline or a formal M4 acceptance result.

The pinned playable game uses `77patch.mud:9–13`. Its `save` command reaches
the MDL SAVE primitive inside DO-SAVE, while `restore` reaches RESTORE inside
DO-RESTORE. The regression in `tests/game_save_restore_xfail.rkt` boots the
unchanged game with fixed epoch 250776000 UTC and enters ordinary commands:
`save`, `north`, `restore`, `look`, `score`, `inventory`. It expects the native
C1 P7 rollback shape: `Restored.`, the saved west-of-house room, and the
saved MOVES count. It is deliberately outside `make test` until implemented.

Command from this worktree:

```sh
TMPDIR=/tmp PLTCOLLECTS=:/home/thomas/project/racket/mdl-racket-zork-harness/.claude/worktrees/c3-game-save \
  raco test tests/game_save_restore_xfail.rkt
```

Exit **1**, at the current strict runtime boundary:

```
RESTORE: restoring a saved image is not supported (maintainer decision 2026-11-23; ADR-0048)
game_save_restore_xfail.rkt: raco test: test raised an exception
```

This failure proves neither a saved image nor a successful resume exists in
the Racket game path. It must not be counted as coverage for
`save.game-restore-command` or `save.player-facing-resume`. The host C2
prompt checkpoint has a different boundary and remains separate.

The SAVE observation regression was also run failing-before: before adding
the `#:save-observer` session keyword it failed to construct a session; after
the first hook implementation, a nested session received the outer DO-SAVE
ATOM (1 of 18 checks failed). Independent review then found that an
interpreted function body inherited the enclosing compiled caller; the
added test failed (`check-false` at line 121, 1 of 23 checks) before the
interpreted boundary was fixed. These are implementation regressions, not
native or golden-reference changes.

The game and Confusion source pins remain `bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3`
and `d94501340842e006791fce0757dc0043b8ec8916` as applicable;
the built native executable was not changed. No source under `.cache/upstream`
was edited. The C1 and P11 native captures remain the executable reference
for the implementation to follow.
