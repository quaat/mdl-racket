#!/usr/bin/env python3
"""Issue #216 native reference probe: what pinned Confusion does when the
1977 Zork player's `save` command cannot write its save file.

Observation only. Read-only with respect to the repository and to
.cache/upstream: every mdli process runs with a fresh disposable copy of
.cache/upstream/mdlzork/mdlzork_771212/patched_confusion under $TMPDIR as its
working directory (or, for the bare-REPL primitive cases, a fresh empty
directory under $TMPDIR). The upstream game directory is hashed before and
after the whole run; the run fails if it changed.

Usage (python3 -I; no third-party modules):

    python3 -I docs/evidence/releases/v0.1.0/dev/216-native-save-probe.py \\
        [--cache-root DIR] [--output FILE] [--keep]

--cache-root is the checkout that holds .cache/ (default: the checkout this
script lives in; a git worktree without .cache must point at the main
checkout). --output defaults to 216-native-save-probe-reference.json next to
this script.

Each game case feeds the faithful entry sequence of run.mud
(<FLOAD "77loadall.mud"> then <SAVE-IT>) followed by player commands on a
pipe, then EOF. stdout and stderr are captured separately. The wall clock is
frozen with scripts/reference/fixed_time.c (compiled into $TMPDIR) and
TZ=UTC, as scripts/boot_reference.py does, so transcripts are reproducible.
The SAVEFILE/ directory of the copy is prepared per case (missing, mode
0555, read-only ZORK.SAVE, ZORK.SAVE as a directory, ZORK.SAVE as a symlink
to /dev/full, ...) and listed (lstat mode, size, SHA-256) before and after.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPT_ROOT = HERE.parents[4]          # repository root of this checkout
SHIM_SRC = SCRIPT_ROOT / "scripts/reference/fixed_time.c"
LOCK_FILE = SCRIPT_ROOT / "sources.lock.json"
GAME_REL = Path(".cache/upstream/mdlzork/mdlzork_771212/patched_confusion")
EXE_REL = Path(".cache/build/confusion_patched/mdli")
FIXED_EPOCH = 250776000                # 1977-12-12 12:00:00 UTC
ENTRY = ['<FLOAD "77loadall.mud">', "<SAVE-IT>"]
SAVE_REL = "SAVEFILE/ZORK.SAVE"
PROMPT = re.compile(r"(?m)^>")
TIMEOUT = 180

# Commands for the baseline: save BEFORE taking the leaflet, so a later
# restore of this image shows "leaflet in the open mailbox".
CMDS_BASELINE = ["look", "open mailbox", "save", "take leaflet", "inventory",
                 "restore", "inventory", "look"]
# Commands for the failure cases: save AFTER taking the leaflet, then drop
# it. After `restore` the three outcomes are distinguishable:
#   leaflet held           -> the image written by THIS session's save
#   leaflet in the mailbox -> the prior (baseline) image
#   leaflet on the ground  -> no restore happened
CMDS_FAIL = ["look", "open mailbox", "take leaflet", "save", "look",
             "inventory", "drop leaflet", "restore", "inventory", "look"]
CMDS_RESTORE_ONLY = ["look", "open mailbox", "take leaflet", "restore",
                     "inventory", "look"]


# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def sha256_any(path: Path) -> str:
    """SHA-256 of a regular file even if its mode denies reading (temporary
    u+r chmod, restored immediately; only ever used inside $TMPDIR copies
    or on readable upstream files)."""
    if os.access(path, os.R_OK):
        return sha256_file(path)
    mode = stat.S_IMODE(os.lstat(path).st_mode)
    os.chmod(path, mode | stat.S_IRUSR)
    try:
        return sha256_file(path)
    finally:
        os.chmod(path, mode)


def manifest(directory: Path) -> dict:
    out = {}
    for p in sorted(directory.rglob("*")):
        if p.is_file() and not p.is_symlink():
            out[p.relative_to(directory).as_posix()] = sha256_any(p)
    return out


def describe(path: Path) -> dict:
    """lstat-based description; never follows symlinks, never reads devices."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return {"exists": False}
    d = {"exists": True, "mode": oct(stat.S_IMODE(st.st_mode))}
    if stat.S_ISLNK(st.st_mode):
        d["kind"] = "symlink"
        d["target"] = os.readlink(path)
    elif stat.S_ISDIR(st.st_mode):
        d["kind"] = "directory"
        d["entries"] = sorted(os.listdir(path)) if os.access(path, os.R_OK | os.X_OK) else None
    elif stat.S_ISREG(st.st_mode):
        d["kind"] = "file"
        d["size"] = st.st_size
        d["sha256"] = sha256_any(path)
    else:
        d["kind"] = "other"
    return d


def savefile_state(game: Path) -> dict:
    sdir = game / "SAVEFILE"
    ls = subprocess.run(["ls", "-la", "--time-style=+", str(sdir)],
                        capture_output=True, text=True)
    lines = (ls.stdout + ls.stderr).replace(str(sdir), "SAVEFILE").splitlines()
    return {"SAVEFILE": describe(sdir), "SAVEFILE/ZORK.SAVE": describe(sdir / "ZORK.SAVE"),
            "ls_la": [re.sub(r"\s+", " ", ln) for ln in lines]}


def canon(text: str) -> str:
    return text.replace("\r\n", "\n").replace("\r", "\n")


def segment(stdout: str, commands: list) -> dict:
    """Split game stdout at RDCOM's '>' prompts and pair segments with inputs.
    Segment 0 is everything before the first prompt (banner + boot)."""
    parts = PROMPT.split(stdout)
    turns = []
    for i, cmd in enumerate(commands):
        turns.append({"input": cmd,
                      "output": parts[i + 1] if i + 1 < len(parts) else None})
    return {"before_first_prompt_tail": parts[0][-400:],
            "prompts_seen": len(parts) - 1, "turns": turns,
            "after_last_input": parts[len(commands) + 1:] if len(parts) > len(commands) + 1 else []}


def make_writable(root: Path) -> None:
    for p in [root] + list(root.rglob("*")):
        try:
            if p.is_symlink():
                continue
            m = stat.S_IMODE(os.lstat(p).st_mode)
            os.chmod(p, m | stat.S_IWUSR | stat.S_IRUSR | (stat.S_IXUSR if p.is_dir() else 0))
        except OSError:
            pass


# ---------------------------------------------------------------------------
# case setups (all operate only inside the disposable copy)
# ---------------------------------------------------------------------------

def rm_save(g):
    p = g / SAVE_REL
    if p.exists() or p.is_symlink():
        p.unlink()


def setup_baseline(g, prior):
    rm_save(g)


def setup_missing_dir(g, prior):
    shutil.rmtree(g / "SAVEFILE")


def setup_dir_0555_empty(g, prior):
    rm_save(g)
    os.chmod(g / "SAVEFILE", 0o555)


def put_prior(g, prior, mode):
    rm_save(g)
    shutil.copyfile(prior, g / SAVE_REL)
    os.chmod(g / SAVE_REL, mode)


def setup_dir_0555_prior(g, prior):
    put_prior(g, prior, 0o644)
    os.chmod(g / "SAVEFILE", 0o555)


def setup_dir_0555_prior_ro(g, prior):
    put_prior(g, prior, 0o444)
    os.chmod(g / "SAVEFILE", 0o555)


def setup_file_0444(g, prior):
    put_prior(g, prior, 0o444)


def setup_save_is_dir(g, prior):
    rm_save(g)
    (g / SAVE_REL).mkdir()


def setup_dev_full(g, prior):
    rm_save(g)
    os.symlink("/dev/full", g / SAVE_REL)


def setup_truncated(g, prior):
    rm_save(g)
    data = prior.read_bytes()
    (g / SAVE_REL).write_bytes(data[: len(data) // 2])


def setup_unreadable(g, prior):
    put_prior(g, prior, 0o000)


def setup_prim_writable(g, prior):
    (g / "SAVEFILE").mkdir(exist_ok=True)
    rm_save(g)


def setup_prim_0555(g, prior):
    setup_prim_writable(g, prior)
    os.chmod(g / "SAVEFILE", 0o555)


def setup_prim_dev_full(g, prior):
    setup_prim_writable(g, prior)
    os.symlink("/dev/full", g / SAVE_REL)


PRIM_FORMS = [
    '<PRIN1 <SAVE "<SAVEFILE>ZORK.SAVE">>',
    '<PRIN1 <TYPE <SAVE "<SAVEFILE>ZORK.SAVE">>>',
    '<PRIN1 "before-restore">',
    '<PRIN1 <RESTORE "<SAVEFILE>ZORK.SAVE">>',
    '<PRIN1 "after-restore">',
]

CASES = [
    # (id, name, cwd kind, setup, entry, commands, needs_prior, description)
    ("1", "baseline", "game", setup_baseline, ENTRY, CMDS_BASELINE, False,
     "SAVEFILE/ writable (0755), no ZORK.SAVE"),
    ("2", "missing-dir", "game", setup_missing_dir, ENTRY, CMDS_FAIL, False,
     "SAVEFILE/ directory removed"),
    ("3", "dir-0555-empty", "game", setup_dir_0555_empty, ENTRY, CMDS_FAIL, False,
     "SAVEFILE/ mode 0555, no ZORK.SAVE"),
    ("4", "dir-0555-prior", "game", setup_dir_0555_prior, ENTRY, CMDS_FAIL, True,
     "SAVEFILE/ mode 0555, prior ZORK.SAVE from case 1 (file mode 0644)"),
    ("4b", "dir-0555-prior-ro", "game", setup_dir_0555_prior_ro, ENTRY, CMDS_FAIL, True,
     "SAVEFILE/ mode 0555, prior ZORK.SAVE from case 1 with file mode 0444"),
    ("5", "file-0444", "game", setup_file_0444, ENTRY, CMDS_FAIL, True,
     "SAVEFILE/ writable, prior ZORK.SAVE from case 1 with file mode 0444"),
    ("6", "save-is-dir", "game", setup_save_is_dir, ENTRY, CMDS_FAIL, False,
     "SAVEFILE/ZORK.SAVE is an (empty) directory"),
    ("7", "dev-full", "game", setup_dev_full, ENTRY, CMDS_FAIL, False,
     "SAVEFILE/ZORK.SAVE is a symlink to /dev/full (open succeeds, writes fail ENOSPC)"),
    ("R1", "restore-truncated", "game", setup_truncated, ENTRY, CMDS_RESTORE_ONLY, True,
     "supplementary: ZORK.SAVE = first half of the case-1 image; restore only"),
    ("R2", "restore-unreadable", "game", setup_unreadable, ENTRY, CMDS_RESTORE_ONLY, True,
     "supplementary: ZORK.SAVE = case-1 image with mode 0000; restore only"),
    ("8.1g", "prim-loaded-writable", "game", setup_prim_writable,
     ['<FLOAD "77loadall.mud">'] + PRIM_FORMS, [], False,
     "primitive SAVE/RESTORE at LISTEN after FLOAD of the game (no SAVE-IT); condition 1"),
    ("8.3g", "prim-loaded-0555", "game", setup_prim_0555,
     ['<FLOAD "77loadall.mud">'] + PRIM_FORMS, [], False,
     "as 8.1g; condition 3 (SAVEFILE/ 0555, no ZORK.SAVE)"),
    ("8.7g", "prim-loaded-dev-full", "game", setup_prim_dev_full,
     ['<FLOAD "77loadall.mud">'] + PRIM_FORMS, [], False,
     "as 8.1g; condition 7 (ZORK.SAVE -> /dev/full)"),
    ("8.1b", "prim-bare-writable", "empty", setup_prim_writable, PRIM_FORMS, [], False,
     "bare mdli REPL in an empty dir with SAVEFILE/; condition 1"),
    ("8.3b", "prim-bare-0555", "empty", setup_prim_0555, PRIM_FORMS, [], False,
     "bare mdli REPL; condition 3"),
    ("8.7b", "prim-bare-dev-full", "empty", setup_prim_dev_full, PRIM_FORMS, [], False,
     "bare mdli REPL; condition 7"),
]


# ---------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------

def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--cache-root", type=Path, default=SCRIPT_ROOT)
    ap.add_argument("--output", type=Path,
                    default=HERE / "216-native-save-probe-reference.json")
    ap.add_argument("--keep", action="store_true", help="keep $TMPDIR work dirs")
    ap.add_argument("--only", nargs="*", help="run only these case ids")
    args = ap.parse_args()

    exe = args.cache_root / EXE_REL
    game_src = args.cache_root / GAME_REL
    if not exe.is_file():
        print(f"missing interpreter {exe}; run `make reference-build`", file=sys.stderr)
        return 2
    if not game_src.is_dir():
        print(f"missing game dir {game_src}; run `make sources`", file=sys.stderr)
        return 2

    lock = json.loads(LOCK_FILE.read_text(encoding="utf-8"))
    upstream_shas = {k: v["commit"] for k, v in lock["sources"].items()}
    head_file = args.cache_root / ".cache/upstream/mdlzork/.git/HEAD"
    checked_out = head_file.read_text().strip() if head_file.is_file() else None

    upstream_before = manifest(game_src)

    work = Path(tempfile.mkdtemp(prefix="mdl-216-probe-",
                                 dir=os.environ.get("TMPDIR") or None))
    shim = work / "fixed_time.so"
    r = subprocess.run(["gcc", "-shared", "-fPIC", "-O2", "-o", str(shim),
                        str(SHIM_SRC), "-ldl"], capture_output=True, text=True)
    if r.returncode != 0:
        print(r.stderr, file=sys.stderr)
        return 2
    env = {"PATH": "/usr/bin:/bin", "LANG": "C", "TZ": "UTC",
           "MDL_FIXED_EPOCH": str(FIXED_EPOCH), "LD_PRELOAD": str(shim)}

    prior = work / "prior-ZORK.SAVE"
    rows = []
    try:
        for cid, name, kind, setup, entry, cmds, needs_prior, desc in CASES:
            if args.only and cid not in args.only:
                continue
            if needs_prior and not prior.is_file():
                rows.append({"id": cid, "name": name, "skipped":
                             "no prior image (case 1 did not produce one)"})
                continue
            d = work / f"case-{cid}-{name}"
            if kind == "game":
                shutil.copytree(game_src, d, symlinks=True)
            else:
                d.mkdir()
            setup(d, prior)
            stdin = "".join(line + "\n" for line in entry + cmds)
            before_sf = savefile_state(d)
            before_all = manifest(d)
            try:
                p = subprocess.run([str(exe)], input=stdin.encode(), cwd=str(d),
                                   env=env, capture_output=True, timeout=TIMEOUT)
                exit_status = p.returncode
                out = canon(p.stdout.decode("utf-8", "replace"))
                err = canon(p.stderr.decode("utf-8", "replace"))
                timed_out = False
            except subprocess.TimeoutExpired as e:
                exit_status, timed_out = None, True
                out = canon((e.stdout or b"").decode("utf-8", "replace"))
                err = canon((e.stderr or b"").decode("utf-8", "replace"))
            after_sf = savefile_state(d)
            after_all = manifest(d)
            changed = {k: {"before": before_all.get(k), "after": after_all.get(k)}
                       for k in sorted(set(before_all) | set(after_all))
                       if before_all.get(k) != after_all.get(k)}
            row = {"id": cid, "name": name, "description": desc, "cwd_kind": kind,
                   "stdin": stdin, "exit_status": exit_status, "timed_out": timed_out,
                   "stdout": out, "stderr": err,
                   "savefile_before": before_sf, "savefile_after": after_sf,
                   "files_changed": changed}
            if cmds:
                row["segmented"] = segment(out, cmds)
            rows.append(row)
            if cid == "1":
                z = d / SAVE_REL
                if z.is_file():
                    shutil.copyfile(z, prior)
            print(f"case {cid} {name}: exit={exit_status} timeout={timed_out} "
                  f"stderr={err.strip()[-80:]!r}")
    finally:
        make_writable(work)
        if not args.keep:
            shutil.rmtree(work, ignore_errors=True)

    upstream_after = manifest(game_src)
    result = {
        "schema_version": 1,
        "name": "216-native-save-probe",
        "recorded_at": datetime.now(timezone.utc).isoformat(),
        "interpreter": {"path": EXE_REL.as_posix(), "sha256": sha256_file(exe)},
        "clock_shim": {"path": "scripts/reference/fixed_time.c",
                       "sha256": sha256_file(SHIM_SRC)},
        "fixed_epoch": FIXED_EPOCH, "child_env": {k: v for k, v in env.items()
                                                  if k != "LD_PRELOAD"},
        "upstream_lock": upstream_shas,
        "mdlzork_checked_out": checked_out,
        "upstream_game_dir": GAME_REL.as_posix(),
        "upstream_game_unchanged": upstream_before == upstream_after,
        "protocol": ("one mdli process per case; cwd = fresh copy of the upstream "
                     "game dir (or an empty dir) under $TMPDIR; stdin = entry forms + "
                     "commands, then EOF; stdout/stderr captured separately"),
        "cases": rows,
    }
    args.output.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n",
                           encoding="utf-8")
    print(f"wrote {args.output}")
    if upstream_before != upstream_after:
        print("ERROR: upstream game dir changed during the run", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
