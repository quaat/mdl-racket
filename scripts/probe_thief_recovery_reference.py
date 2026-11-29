#!/usr/bin/env python3
"""Capture the long thief recovery route using the pinned interpreter."""

import argparse
import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import probe_session_reference as psr  # noqa: E402
from probe_death_scenario_reference import PINNED_SHA256, THIEF_DIAG_FORMS  # noqa: E402
from probe_house_cellar_reference import game_part, parse_diag  # noqa: E402

PIN = "bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3"
FIELDS = (
    "here", "aobjs", "moves", "raw_score", "ascore", "deaths", "thief_oroom",
    "thief_ocapac", "thief_fighting", "robber_hobjs", "robber_haction",
    "paint_oroom", "paint_ocan", "paint_ofval", "paint_otval", "chali_oroom",
    "chali_takebit", "tcase_contents",
)


def verify_source_tree():
    relative = psr.GAME.relative_to(psr.UPSTREAM_ROOT)
    tree = subprocess.check_output([
        "git", "--no-replace-objects", "-C", psr.UPSTREAM_ROOT,
        "ls-tree", "-rz", PIN, "--", relative,
    ])
    hashes = {}
    for entry in tree.rstrip(b"\0").split(b"\0"):
        metadata, filename = entry.split(b"\t", 1)
        mode, kind, oid = metadata.split()
        name = Path(filename.decode("ascii")).relative_to(relative)
        path = psr.GAME / name
        if mode != b"100644" or kind != b"blob" or path.is_symlink() or not path.is_file():
            raise SystemExit(f"invalid pinned game file: {name}")
        content = path.read_bytes()
        header = f"blob {len(content)}\0".encode("ascii")
        if hashlib.sha1(header + content, usedforsecurity=False).hexdigest().encode() != oid:
            raise SystemExit(f"pinned game content changed: {name}")
        hashes[name.as_posix()] = psr.sha256_bytes(content)
    entries = {path.relative_to(psr.GAME).as_posix()
               for path in psr.GAME.rglob("*") if path.is_symlink() or not path.is_dir()}
    if entries != hashes.keys():
        raise SystemExit("unexpected entries in the pinned game tree")
    return hashes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("route", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    route = json.loads(args.route.read_text(encoding="utf-8"))
    commands = route["commands"]
    source = subprocess.check_output(
        ["git", "--no-optional-locks", "-C", psr.UPSTREAM_ROOT, "rev-parse", "HEAD"], text=True,
    ).strip()
    before = psr.manifest(psr.GAME)
    if source != PIN or psr.sha256_file(psr.EXE) != PINNED_SHA256:
        raise SystemExit("the pinned game and Confusion build are required")
    hashes = verify_source_tree()
    boot = '<FLOAD "77loadall.mud">\n'
    play = "<SAVE-IT>\n" + psr.lines(*commands)
    with tempfile.TemporaryDirectory(prefix="mdl-thief-recovery-") as directory:
        base = Path(directory)
        shim = psr.build_shim(psr.DEFAULT_SHIM_SRC, base)
        captures = [
            psr.run_case({"name": name, "input": boot + prelude + play}, base, shim)
            for name, prelude in (("transcript-1", ""), ("transcript-2", ""),
                                  ("diagnostic", THIEF_DIAG_FORMS))
        ]
    if before != psr.manifest(psr.GAME) or psr.sha256_file(psr.EXE) != PINNED_SHA256:
        raise SystemExit("pinned game files or executable changed during capture")
    if any(c["exit_status"] != 0 or c["stderr_raw"] for c in captures):
        raise SystemExit("native route did not quit normally in each repetition")
    outputs = [game_part(c["stdout_raw"]) for c in captures]
    if not outputs[0] or outputs[0] != outputs[1] or outputs[0] != outputs[2]:
        raise SystemExit("native transcripts or diagnostic game output differ")
    diagnostic = parse_diag(captures[2]["diag_log"])
    checkpoints = diagnostic["checkpoints"]
    if len(checkpoints) != len(commands) + 1:
        raise SystemExit("expected one checkpoint per input and one at QUIT")
    compact = {
        "schema": 1,
        "route_sha256": psr.sha256_file(args.route),
        "source_commit": source,
        "source_sha256": hashes,
        "confusion_sha256": PINNED_SHA256,
        "clock": {"epoch": psr.EPOCH, "tz": "UTC"},
        "shim_sha256": psr.sha256_file(psr.DEFAULT_SHIM_SRC),
        "diagnostic_forms_sha256": psr.sha256_bytes(THIEF_DIAG_FORMS.encode("ascii")),
        "diagnostic_log_sha256": psr.sha256_bytes(captures[2]["diag_log"].encode("latin-1")),
        "natural_seed_arguments": diagnostic["random_draws"][0]["args"],
        "exit_statuses": [c["exit_status"] for c in captures],
        "stdout_sha256": psr.sha256_bytes(outputs[0].encode("latin-1")),
        "stdout": outputs[0],
        "checkpoints": [
            {"turn": k, **{field: checkpoints[k][field] for field in FIELDS}}
            for k in route["observe_after"]
        ],
    }
    args.output.write_text(json.dumps(compact, indent=2) + "\n", encoding="utf-8")
    print(f"captured {len(commands)} commands and {len(compact['checkpoints'])} checkpoints")


if __name__ == "__main__":
    main()
