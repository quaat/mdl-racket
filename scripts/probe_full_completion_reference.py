#!/usr/bin/env python3
"""Capture the pinned December 1977 completion route and its resume variant."""

import argparse
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

import probe_session_reference as psr
from probe_house_cellar_reference import game_part, parse_diag
from probe_thief_recovery_reference import PIN, PINNED_SHA256, THIEF_DIAG_FORMS, verify_source_tree

CHECKPOINT_FIELDS = (
    "here", "aobjs", "moves", "raw_score", "ascore", "deaths", "clock_events",
    "tcase_contents", "thief_ocapac", "robber_hobjs", "paint_ocan", "lamp_olight",
    "vehicle", "light_shaft", "score_max", "glacier", "rainbow", "gate", "cage",
    "bucket_top", "carousel_flip", "safe",
)
ADDITIONAL_FIELDS = {
    "vehicle": "<COND (<AVEHICLE ,WINNER> <OID <AVEHICLE ,WINNER>>)>",
    "light_shaft": ",LIGHT-SHAFT", "score_max": ",SCORE-MAX",
    "glacier": ",GLACIER-FLAG!-FLAG", "rainbow": ",RAINBOW!-FLAG",
    "gate": ",LLD-FLAG!-FLAG", "cage": ",CAGE-SOLVE!-FLAG",
    "bucket_top": ",BUCKET-TOP!-FLAG", "carousel_flip": ",CAROUSEL-FLIP!-FLAG",
    "safe": ",SAFE-FLAG!-FLAG",
}
DIAGNOSTIC = THIEF_DIAG_FORMS.replace(
    '<DIAG "CP-END" ,DIAG-N>',
    " ".join(f'<DIAG "CP-{name.upper().replace("_", "-")}" {expression}>'
             for name, expression in ADDITIONAL_FIELDS.items()) + ' <DIAG "CP-END" ,DIAG-N>',
)
# The final game prints its SCORE question both on "score" and "quit".
RESULT = "Your score would be 500 [total of 500 points]"
RANK = "This score gives you the rank of Cheater."


def require_completion(stdout):
    if stdout.count(RESULT) != 2 or stdout.count(RANK) != 2:
        raise SystemExit("the score and quit commands must each report 500 points")


def fresh_route(route, base, shim):
    if route["clock"] != {"epoch": psr.EPOCH, "tz": "UTC"}:
        raise SystemExit("route clock differs from the native capture protocol")
    commands = psr.lines(*route["commands"])
    boot = '<FLOAD "77loadall.mud">\n'
    captures = [
        psr.run_case({"name": label, "input": boot + probe + "<SAVE-IT>\n" + commands},
                     base, shim)
        for label, probe in (("fresh-1", ""), ("fresh-2", ""), ("fresh-diagnostic", DIAGNOSTIC))
    ]
    if any(c["exit_status"] != 0 or c["stderr_raw"] for c in captures):
        raise SystemExit("native completion process failed")
    game = game_part(captures[0]["stdout_raw"])
    if any(game_part(c["stdout_raw"]) != game for c in captures[1:]):
        raise SystemExit("native completion repetition or diagnostic transcript differs")
    require_completion(game)
    log = captures[-1]["diag_log"]
    diag = parse_diag(log)
    checkpoints = diag["checkpoints"]
    if len(checkpoints) != len(route["commands"]) + 1:
        raise SystemExit("input reads do not map one-to-one to the completion route")
    return {
        "stdout": game,
        "stdout_sha256": psr.sha256_bytes(game.encode("latin-1")),
        "exit_statuses": [c["exit_status"] for c in captures],
        "diagnostic_log_sha256": psr.sha256_bytes(log.encode("latin-1")),
        "seed_arguments": diag["random_draws"][0]["args"],
        "checkpoints": [
            {"turn": k, **{f: checkpoints[k][f] for f in CHECKPOINT_FIELDS}}
            for k in route["observe_after"]
        ],
    }


def resume_route(route, game, shim):
    shutil.copytree(psr.GAME, game)
    slot = game / "SAVEFILE/ZORK.SAVE"
    slot.unlink()
    cuts = route["resumes"]
    epochs = [route["clock"]["epoch"], *(c["next_epoch"] for c in cuts)]
    commands = route["commands"]
    endpoints = [0, *(c["after"] for c in cuts), len(commands)]
    results = []
    for i, (start, end, epoch) in enumerate(zip(endpoints[:-1], endpoints[1:], epochs, strict=True)):
        inputs = commands[start:end]
        if i:
            inputs = ["restore", *inputs]
        if i < len(cuts):
            inputs = [*inputs, "save", "quit", "y"]
        process = subprocess.run(
            [str(psr.EXE)], cwd=game, timeout=120, capture_output=True,
            env={**os.environ, "TZ": "UTC", "MDL_FIXED_EPOCH": str(epoch), "LD_PRELOAD": str(shim)},
            input=(psr.ENTRY + psr.lines(*inputs)).encode("ascii"),
        )
        stdout = game_part(process.stdout.decode("latin-1"))
        if process.returncode or process.stderr or not stdout or not slot.is_file():
            raise SystemExit(f"native completion resume process {i + 1} failed")
        if i and stdout.count("Restored.\n") != 1:
            raise SystemExit(f"native completion resume process {i + 1} did not restore")
        if i < len(cuts) and stdout.count("Saving.\n") != 1:
            raise SystemExit(f"native completion resume process {i + 1} did not save")
        print(f"resume process {i + 1}: exit={process.returncode}, epoch={epoch}", flush=True)
        results.append({
            "stdout": stdout, "stdout_sha256": psr.sha256_bytes(stdout.encode("latin-1")),
            "exit_status": process.returncode, "slot_sha256": psr.sha256_file(slot),
        })
    require_completion(results[-1]["stdout"])
    if results[0]["slot_sha256"] == results[1]["slot_sha256"]:
        raise SystemExit("native resave did not advance the slot")
    if results[1]["slot_sha256"] != results[2]["slot_sha256"]:
        raise SystemExit("native restore unexpectedly changed the slot")
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("route", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    route = json.loads(args.route.read_text(encoding="utf-8"))
    tree = verify_source_tree()
    if psr.sha256_file(psr.EXE) != PINNED_SHA256:
        raise SystemExit("the pinned Confusion build is required")
    with tempfile.TemporaryDirectory(prefix="mdl-completion-reference-") as directory:
        base = Path(directory)
        shim = psr.build_shim(psr.DEFAULT_SHIM_SRC, base)
        fresh = fresh_route(route, base, shim)
        resume = resume_route(route, base / "resume-1", shim)
        repeat = resume_route(route, base / "resume-2", shim)
        for first, second in zip(resume, repeat, strict=True):
            if (first["stdout"], first["exit_status"]) != (second["stdout"], second["exit_status"]):
                raise SystemExit("native completion resume transcript repetition differs")
            first["repeat_slot_sha256"] = second["slot_sha256"]
    if tree != verify_source_tree() or psr.sha256_file(psr.EXE) != PINNED_SHA256:
        raise SystemExit("pinned sources or executable changed during capture")
    reference = {
        "schema": 1, "source_commit": PIN, "source_sha256": tree,
        "confusion_sha256": PINNED_SHA256, "route_sha256": psr.sha256_file(args.route),
        "shim_sha256": psr.sha256_file(psr.DEFAULT_SHIM_SRC),
        "diagnostic_sha256": psr.sha256_bytes(DIAGNOSTIC.encode("ascii")),
        "fresh": fresh, "resumed": resume,
    }
    args.output.write_text(json.dumps(reference, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
