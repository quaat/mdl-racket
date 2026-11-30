#!/usr/bin/env python3
"""Release qualification and acceptance (ADR-0066; #214 A7).

  release_check.py check    --version V --platform ID [--keep-going] [--dry-run]
  release_check.py accept   --version V
  release_check.py template --version V [--check]

Everything is declared in docs/evidence/releases/<V>/release-manifest.json
(schema_version 1; an unknown key anywhere is an error). Nothing is discovered
at run time.

`check` (`make release-check PLATFORM=<id>`) is the automated technical
qualification of the checked-out commit on one declared platform. It refuses
to start unless the tracked tree is clean, no index entry is marked
assume-unchanged or skip-worktree, the manifest agrees with the repository
(source pins, the 13 game-file hashes, the M4 baseline unchanged) and the
toolchain is the platform's (Racket version and VM, OS, architecture, runner).
It then runs the platform's checks in the declared order. A `pending-stage-X`
placeholder is reported NOT RUN, never executed and never PASS. `make
m4-check` must exit 0 with its four technical terms PASS. `make m4-accept`
must fail (make reports the recipe's exit 3 as its own exit 2) with
M4_ACCEPTED NOT YET whose single reason is the M4 revision binding (the R5
record's reviewed commit is older than this commit); any other unmet M4
requirement fails the check. Both are judged from the JSON reports m4_check
writes, never from console text. The report goes to
docs/evidence/releases/<V>/qualification/<ID>.json, logs to
artifacts/release-check/<V>/<ID>/. `--dry-run` prints the plan and writes
nothing. There is no option to run a subset: a run either runs every check of
the platform or stops at the first FAIL (unless --keep-going) and reports the
rest NOT RUN.

`accept` (`make release-accept`) validates, fail-closed and reading only what
is committed at HEAD: the manifest; a qualification report for every required
platform, each PASS and bound to the same reviewed commit (reports of
platforms that are not required may be present, bound to the same commit,
with any result); the reviewed commit is an ancestor of HEAD and every path
changed since it is one of qualification/, TECHNICAL-REPORT.md, SHA256SUMS,
PROVENANCE.json or MAINTAINER-RECORD.md inside that version's directory; the
tracked tree is clean with no hidden index flags; SHA256SUMS (with no
artifacts declared, which is the case until packaging, Stage F, SHA256SUMS
and PROVENANCE.json must be absent or empty); the required evidence files;
and the maintainer's committed MAINTAINER-RECORD.md with its required fields.
The record is checked for form and binding, never for truth.

`template` writes MAINTAINER-RECORD-TEMPLATE.md from the manifest (`--check`
only compares). The template is refused as a record.

Exit codes
  check:    0 every check of the platform PASS (report written, result PASS);
            1 a check FAILed (report written, result FAIL), or the manifest is
              invalid, or a precondition failed (nothing run, no report);
            2 usage (unknown platform or version, bad arguments);
            3 nothing failed but a check is NOT RUN (a pending placeholder):
              report written with result NOT RUN, never a qualification; also
              --dry-run (nothing written).
  accept:   0 accepted; 1 invalid or refused; 2 usage;
            3 not yet: well-formed but incomplete (a required report, the
              maintainer record or a required evidence file is missing).
  template: 0 written or up to date; 1 manifest invalid or (--check) stale;
            2 usage.
Through make, a non-zero script exit shows as "Error N" and make exits 2.

A PASS is a technical result of one commit on one configuration. Only the
maintainer's committed record accepts a release; an agent never writes it.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform as host_platform
import re
import shutil
import signal
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))
from scripts import m4_check as m4  # noqa: E402

PASS, FAIL, NOT_RUN, NOT_YET = m4.PASS, m4.FAIL, m4.NOT_RUN, m4.NOT_YET
EXIT_OK, EXIT_INVALID, EXIT_USAGE, EXIT_NOT_YET = 0, 1, 2, 3

SCHEMA_VERSION = 1
REPORT_SCHEMA_VERSION = 1
RELEASES_REL = "docs/evidence/releases"
MANIFEST_NAME = "release-manifest.json"
QUAL_DIR = "qualification"
RECORD_NAME = "MAINTAINER-RECORD.md"
TEMPLATE_NAME = "MAINTAINER-RECORD-TEMPLATE.md"
SUMS_NAME = "SHA256SUMS"
PROVENANCE_NAME = "PROVENANCE.json"
TECH_REPORT_NAME = "TECHNICAL-REPORT.md"
# Paths (relative to the version directory) that may change between the
# reviewed commit and the accepted revision (ADR-0066).
ACCEPT_DELTA_FILES = (TECH_REPORT_NAME, SUMS_NAME, PROVENANCE_NAME, RECORD_NAME)
M4_MANIFEST_REL = "tests/scenarios/m4-manifest.json"
GAME_MANIFEST_REL = "zork/pinned-game-manifest.rkt"
LOCK_REL = "sources.lock.json"
GAME_FILE_COUNT = 13
PER_PREFIX_TARGET = m4.PER_PREFIX_TARGET
M4_TECHNICAL_TERMS = m4.TERMS[:-1]

VERSION_RE = re.compile(r"v\d+\.\d+\.\d+(?:-rc\.\d+)?")
ID_RE = re.compile(r"[a-z0-9][a-z0-9._-]*")
SHA1_RE = re.compile(r"[0-9a-f]{40}")
SHA256_RE = re.compile(r"[0-9a-f]{64}")
PENDING_RE = re.compile(r"pending-stage-[A-F]")
CATEGORIES = ("regression", "conformance", "m4", "installation", "usability",
              "persistence", "packaging", "licensing")
# Every required platform must declare a check in each of these categories
# (ADR-0066: installation, usability, persistence, packaging and licensing),
# so a manifest edit cannot quietly drop one.
RELEASE_CATEGORIES = ("installation", "usability", "persistence", "packaging", "licensing")
KINDS = ("command", "m4-check", "m4-accept")
RUNNERS = ("github-actions", "local")
VMS = {"racket": "bc", "chez-scheme": "cs"}

# The maintainer record's required one-line fields and sections. The manifest
# repeats them for readers; the validator enforces this list, and a manifest
# that differs is invalid.
RECORD_FIELDS = ("Version", "Reviewed commit", "Decision", "Accepted by", "Date",
                 "Limitations acknowledged")
RECORD_SECTIONS = ("Platform results",)
TEMPLATE_MARKER = "<!-- release-record-template"
DRAFT_MARKER = "<!-- release-record-draft"

TOP_REQUIRED = {"schema_version", "version", "m4_baseline", "sources", "platforms", "checks",
                "required_evidence", "permitted_deviations", "maintainer_acceptance",
                "artifacts"}
TOP_OPTIONAL = {"note"}
BASELINE_KEYS = {"tag", "commit", "record", "record_reviewed_commit", "manifest"}
SOURCES_KEYS = {"lock_file", "pins", "game_files"}
GAME_KEYS = {"commit", "directory", "manifest_source", "files"}
GAME_FILE_KEYS = {"name", "sha256"}
PLATFORM_REQUIRED = {"id", "required", "os", "arch", "racket_version", "racket_vm", "runner",
                     "checks"}
PLATFORM_OPTIONAL = {"note"}
CHECK_COMMON = {"id", "category", "description", "status"}
CHECK_ACTIVE_REQUIRED = CHECK_COMMON | {"kind", "timeout_s"}
# m4_check stops each of its targets after --target-timeout seconds (default
# 1800); the per-prefix protocol needs far more on CS, so an M4 check declares
# its own per-target timeout, passed through M4_CHECK_ARGS and judged in the
# report's mode.target_timeout_s.
M4_TIMEOUT_KEY = "m4_target_timeout_s"
M4_KINDS = ("m4-check", "m4-accept")
CHECK_PENDING_REQUIRED = CHECK_COMMON | {"reason"}
DEVIATION_KEYS = {"id", "description", "reference"}
ACCEPTANCE_KEYS = {"record", "template", "required_fields", "required_sections", "decision",
                   "policy"}
REPORT_KEYS = {"schema_version", "kind", "version", "platform", "required", "generated_at",
               "commit", "tree", "manifest", "toolchain", "checks", "artifacts", "result",
               "exit_policy", "claim"}
REPORT_CHECK_KEYS = {"id", "category", "kind", "command", "timeout_s", "expected",
                     "exit_code", "result", "reason", "log", "duration_s", "m4_report"}


# --------------------------------------------------------------------------
# git (every call names the repository root; tests pass a temporary one)

def _git(root: Path, *args: str) -> bytes | None:
    try:
        r = subprocess.run(["git", "-c", f"safe.directory={root}", *args], cwd=root,
                           capture_output=True)
    except OSError:
        return None
    return r.stdout if r.returncode == 0 else None


def git(root: Path, *args: str) -> str | None:
    out = _git(root, *args)
    return None if out is None else out.decode("utf-8", "replace").strip()


def git_show(root: Path, rev: str, rel: str) -> bytes | None:
    return _git(root, "show", f"{rev}:{rel}")


def git_entry(root: Path, rev: str, rel: str) -> tuple[str, str] | None:
    """(mode, type) of one path at a revision, or None when absent."""
    out = _git(root, "ls-tree", "-z", rev, "--", rel)
    if not out:
        return None
    for item in out.split(b"\0"):
        if not item:
            continue
        meta, _, path = item.decode("utf-8", "replace").partition("\t")
        if path == rel:
            mode, kind, _ = meta.split(" ", 2)
            return mode, kind
    return None


def git_dir_files(root: Path, rev: str, rel_dir: str) -> dict[str, str] | None:
    """{path: mode} of every blob under a directory at a revision."""
    out = _git(root, "ls-tree", "-r", "-z", rev, "--", rel_dir.rstrip("/") + "/")
    if out is None:
        return None
    files = {}
    for item in out.split(b"\0"):
        if item:
            meta, _, path = item.decode("utf-8", "replace").partition("\t")
            files[path] = meta.split(" ", 1)[0]
    return files


def is_ancestor(root: Path, a: str, b: str) -> bool:
    return git(root, "merge-base", "--is-ancestor", a, b) is not None


def commit_exists(root: Path, sha: str) -> bool:
    return git(root, "cat-file", "-e", f"{sha}^{{commit}}") is not None


def tree_problems(root: Path) -> list[str]:
    """The tracked tree is clean and no index entry hides an edit (the M4
    gate's rule, ADR-0063 amendment of 2026-11-29)."""
    problems = []
    raw = _git(root, "status", "--porcelain", "--untracked-files=no")
    dirty = None if raw is None else raw.decode("utf-8", "replace").splitlines()
    if dirty is None:
        problems.append("git status is unavailable; a clean tracked tree cannot be shown")
    elif dirty:
        problems.append("the tracked working tree has uncommitted changes: "
                        + ", ".join(ln[3:] for ln in dirty[:8]))
    flags = git(root, "ls-files", "-v")
    if flags is None:
        problems.append("git ls-files is unavailable; hidden index flags cannot be ruled out")
    else:
        hidden = [ln[2:] for ln in flags.splitlines() if ln[:1] == "S" or ln[:1].islower()]
        if hidden:
            problems.append("tracked files are marked assume-unchanged or skip-worktree: "
                            + ", ".join(hidden[:8]))
    return problems


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _no_duplicates(pairs):
    out = {}
    for k, v in pairs:
        if k in out:
            raise ValueError(f"duplicate key {k!r}")
        out[k] = v
    return out


def _no_constant(name):
    raise ValueError(f"non-finite number {name}")


def strict_json(text):
    """json.loads that refuses duplicate keys and NaN/Infinity."""
    return json.loads(text, object_pairs_hook=_no_duplicates, parse_constant=_no_constant)


# --------------------------------------------------------------------------
# Manifest schema (pure)

def version_dir(version: str) -> str:
    return f"{RELEASES_REL}/{version}"


def _keys(obj, required: set, optional: set, where: str, problems: list[str]) -> bool:
    if not isinstance(obj, dict):
        problems.append(f"{where} must be an object")
        return False
    for k in sorted(required - obj.keys()):
        problems.append(f"{where}: missing key {k!r}")
    for k in sorted(obj.keys() - required - optional):
        problems.append(f"{where}: unknown key {k!r}")
    return True


def _str(obj: dict, key: str, where: str, problems: list[str], pattern=None) -> str | None:
    v = obj.get(key)
    if not isinstance(v, str) or not v.strip():
        problems.append(f"{where}.{key} must be a non-empty string")
        return None
    if pattern is not None and not pattern.fullmatch(v):
        problems.append(f"{where}.{key} {v!r} does not match {pattern.pattern}")
        return None
    return v


def _relpath_ok(p) -> bool:
    return (isinstance(p, str) and p and not p.startswith("/") and "\\" not in p
            and ".." not in p.split("/") and "" not in p.split("/"))


def manifest_problems(man, version: str) -> list[str]:
    """Schema v1 of release-manifest.json. Unknown keys are errors."""
    problems: list[str] = []
    if not _keys(man, TOP_REQUIRED, TOP_OPTIONAL, "manifest", problems):
        return problems
    sv = man.get("schema_version")
    if sv != SCHEMA_VERSION or isinstance(sv, bool):
        problems.append(f"schema_version is {sv!r}; this validator reads {SCHEMA_VERSION}")
        return problems
    if man.get("version") != version:
        problems.append(f"version is {man.get('version')!r}, the directory is {version!r}")
    if "note" in man and not isinstance(man["note"], str):
        problems.append("manifest.note must be a string")

    b = man.get("m4_baseline")
    if _keys(b, BASELINE_KEYS, set(), "m4_baseline", problems):
        _str(b, "tag", "m4_baseline", problems)
        _str(b, "commit", "m4_baseline", problems, SHA1_RE)
        _str(b, "record_reviewed_commit", "m4_baseline", problems, SHA1_RE)
        for k in ("record", "manifest"):
            if not _relpath_ok(b.get(k)):
                problems.append(f"m4_baseline.{k} must be a repository-relative path")

    s = man.get("sources")
    if _keys(s, SOURCES_KEYS, set(), "sources", problems):
        if s.get("lock_file") != LOCK_REL:
            problems.append(f"sources.lock_file must be {LOCK_REL!r}")
        pins = s.get("pins")
        if not isinstance(pins, dict) or not pins or not all(
                isinstance(v, str) and SHA1_RE.fullmatch(v) for v in pins.values()):
            problems.append("sources.pins must map each source to a 40-hex commit")
        g = s.get("game_files")
        if _keys(g, GAME_KEYS, set(), "sources.game_files", problems):
            _str(g, "commit", "sources.game_files", problems, SHA1_RE)
            _str(g, "directory", "sources.game_files", problems)
            if g.get("manifest_source") != GAME_MANIFEST_REL:
                problems.append(f"sources.game_files.manifest_source must be "
                                f"{GAME_MANIFEST_REL!r}")
            files = g.get("files")
            if not isinstance(files, list) or len(files) != GAME_FILE_COUNT:
                problems.append(f"sources.game_files.files must list the {GAME_FILE_COUNT} "
                                "game files")
            else:
                names = []
                for i, f in enumerate(files):
                    w = f"sources.game_files.files[{i}]"
                    if _keys(f, GAME_FILE_KEYS, set(), w, problems):
                        names.append(_str(f, "name", w, problems))
                        _str(f, "sha256", w, problems, SHA256_RE)
                if len(set(names)) != len(names):
                    problems.append("sources.game_files.files names a file twice")

    checks = man.get("checks")
    check_ids: dict[str, dict] = {}
    if not isinstance(checks, list) or not checks:
        problems.append("checks must be a non-empty list")
        checks = []
    for i, c in enumerate(checks):
        w = f"checks[{i}]"
        if not isinstance(c, dict):
            problems.append(f"{w} must be an object")
            continue
        status = c.get("status")
        if status == "active":
            run_keys = {"make", "argv"} & c.keys()
            m4kind = c.get("kind") in M4_KINDS
            _keys(c, CHECK_ACTIVE_REQUIRED | ({M4_TIMEOUT_KEY} if m4kind else set()),
                  {"make", "argv"}, w, problems)
            if m4kind and M4_TIMEOUT_KEY in c:
                t = c[M4_TIMEOUT_KEY]
                if not isinstance(t, (int, float)) or isinstance(t, bool) or t <= 0:
                    problems.append(f"{w}.{M4_TIMEOUT_KEY} must be a positive number")
            if len(run_keys) != 1:
                problems.append(f"{w}: an active check declares exactly one of 'make' or 'argv'")
            kind = c.get("kind")
            if kind not in KINDS:
                problems.append(f"{w}.kind {kind!r} is not one of {', '.join(KINDS)}")
            if "make" in c and (not isinstance(c["make"], str) or not ID_RE.fullmatch(c["make"])):
                problems.append(f"{w}.make must be a make target name")
            if "argv" in c and (not isinstance(c["argv"], list) or not c["argv"] or not all(
                    isinstance(a, str) and a for a in c["argv"])):
                problems.append(f"{w}.argv must be a non-empty list of strings")
            if kind in ("m4-check", "m4-accept") and c.get("make") != kind:
                problems.append(f"{w}: a {kind} check runs `make {kind}`")
            t = c.get("timeout_s")
            if not isinstance(t, (int, float)) or isinstance(t, bool) or t <= 0:
                problems.append(f"{w}.timeout_s must be a positive number")
        elif isinstance(status, str) and PENDING_RE.fullmatch(status):
            _keys(c, CHECK_PENDING_REQUIRED, set(), w, problems)
            _str(c, "reason", w, problems)
        else:
            _keys(c, CHECK_COMMON, set(), w, problems)
            problems.append(f"{w}.status {status!r} is neither 'active' nor "
                            "'pending-stage-<A-F>'")
        cid = _str(c, "id", w, problems, ID_RE)
        _str(c, "description", w, problems)
        if c.get("category") not in CATEGORIES:
            problems.append(f"{w}.category {c.get('category')!r} is not one of "
                            + ", ".join(CATEGORIES))
        if cid:
            if cid in check_ids:
                problems.append(f"check {cid} is declared twice")
            check_ids[cid] = c

    plats = man.get("platforms")
    if not isinstance(plats, list) or not plats:
        problems.append("platforms must be a non-empty list")
        plats = []
    seen: set[str] = set()
    used: set[str] = set()
    for i, p in enumerate(plats):
        w = f"platforms[{i}]"
        if not _keys(p, PLATFORM_REQUIRED, PLATFORM_OPTIONAL, w, problems):
            continue
        pid = _str(p, "id", w, problems, ID_RE)
        if pid in seen:
            problems.append(f"platform {pid} is declared twice")
        seen.add(pid)
        if not isinstance(p.get("required"), bool):
            problems.append(f"{w}.required must be true or false")
        _str(p, "os", w, problems)
        _str(p, "arch", w, problems)
        _str(p, "racket_version", w, problems, re.compile(r"\d+\.\d+(?:\.\d+)*"))
        if p.get("racket_vm") not in VMS.values():
            problems.append(f"{w}.racket_vm must be one of {', '.join(VMS.values())}")
        if p.get("runner") not in RUNNERS:
            problems.append(f"{w}.runner must be one of {', '.join(RUNNERS)}")
        pc = p.get("checks")
        if not isinstance(pc, list) or not pc or not all(isinstance(c, str) for c in pc) \
                or len(set(pc)) != len(pc):
            problems.append(f"{w}.checks must be a non-empty list of distinct check ids")
            continue
        for cid in pc:
            if cid not in check_ids:
                problems.append(f"platform {pid} names undeclared check {cid!r}")
        used.update(pc)
        kinds = {check_ids[c].get("kind") for c in pc if c in check_ids}
        cats = {check_ids[c].get("category") for c in pc if c in check_ids}
        for k in ("m4-check", "m4-accept"):
            if k not in kinds:
                problems.append(f"platform {pid} has no {k} check (ADR-0066 requires both)")
        if p.get("required") is True:
            for cat in RELEASE_CATEGORIES:
                if cat not in cats:
                    problems.append(f"required platform {pid} has no {cat} check")
    if plats and not any(isinstance(p, dict) and p.get("required") is True for p in plats):
        problems.append("no platform is required")
    for cid in sorted(set(check_ids) - used):
        problems.append(f"check {cid} is used by no platform")

    ev = man.get("required_evidence")
    if not isinstance(ev, list) or not all(_relpath_ok(e) for e in ev) or len(set(ev)) != len(ev):
        problems.append("required_evidence must be a list of distinct paths relative to the "
                        "version directory")
    devs = man.get("permitted_deviations")
    if not isinstance(devs, list):
        problems.append("permitted_deviations must be a list")
    else:
        for i, d in enumerate(devs):
            w = f"permitted_deviations[{i}]"
            if _keys(d, DEVIATION_KEYS, set(), w, problems):
                _str(d, "id", w, problems, ID_RE)
                _str(d, "description", w, problems)
                if not _relpath_ok(d.get("reference")):
                    problems.append(f"{w}.reference must be a repository-relative path")

    a = man.get("maintainer_acceptance")
    if _keys(a, ACCEPTANCE_KEYS, set(), "maintainer_acceptance", problems):
        if a.get("record") != RECORD_NAME:
            problems.append(f"maintainer_acceptance.record must be {RECORD_NAME!r}")
        if a.get("template") != TEMPLATE_NAME:
            problems.append(f"maintainer_acceptance.template must be {TEMPLATE_NAME!r}")
        if a.get("required_fields") != list(RECORD_FIELDS):
            problems.append("maintainer_acceptance.required_fields must be "
                            f"{list(RECORD_FIELDS)} (enforced by scripts/release_check.py)")
        if a.get("required_sections") != list(RECORD_SECTIONS):
            problems.append("maintainer_acceptance.required_sections must be "
                            f"{list(RECORD_SECTIONS)}")
        if a.get("decision") != "ACCEPTED":
            problems.append("maintainer_acceptance.decision must be 'ACCEPTED'")
        _str(a, "policy", "maintainer_acceptance", problems)

    if not isinstance(man.get("artifacts"), list):
        problems.append("artifacts must be a list")
    return problems


def platform_by_id(man: dict, pid: str) -> dict | None:
    return next((p for p in man.get("platforms", []) if p.get("id") == pid), None)


def checks_by_id(man: dict) -> dict[str, dict]:
    return {c["id"]: c for c in man.get("checks", [])}


# --------------------------------------------------------------------------
# Manifest against the repository at a revision

GAME_ENTRY_RE = re.compile(r'\("([^"\s]+)"\s+"([0-9a-f]{64})"\)')
GAME_COMMIT_RE = re.compile(r'\(define pinned-game-commit "([0-9a-f]{40})"\)')


def parse_game_manifest(text: str) -> tuple[str | None, list[tuple[str, str]]]:
    m = GAME_COMMIT_RE.search(text)
    return (m.group(1) if m else None), GAME_ENTRY_RE.findall(text)


def m4_r5_requirement(m4_manifest: dict) -> list[dict]:
    return [r for r in m4_manifest.get("m4_plan_requirements", [])
            if str(r.get("id", "")).startswith("R5")]


def _json_at(root: Path, rev: str, rel: str):
    raw = git_show(root, rev, rel)
    if raw is None:
        return None
    try:
        return strict_json(raw.decode("utf-8"))
    except (UnicodeError, ValueError):
        return None


def repo_problems(root: Path, man: dict, rev: str = "HEAD",
                  require_tag: bool = False) -> tuple[list[str], list[str], str | None]:
    """The manifest agrees with the repository at `rev`: source pins, the 13
    game-file hashes, the M4 baseline (commit, tag, unchanged M4 manifest and
    record, the record's reviewed commit) and the deviation references.
    Returns (problems, notes, R5 requirement id)."""
    problems: list[str] = []
    notes: list[str] = []
    lock = _json_at(root, rev, LOCK_REL)
    try:
        lock_pins = {k: v["commit"] for k, v in lock["sources"].items()}
    except (TypeError, KeyError, AttributeError):
        lock_pins = None
        problems.append(f"{LOCK_REL} cannot be read at {rev}")
    src = man["sources"]
    if lock_pins is not None and src["pins"] != lock_pins:
        problems.append(f"sources.pins {src['pins']} differ from {LOCK_REL} {lock_pins}")
    g = src["game_files"]
    if lock_pins is not None and g["commit"] != lock_pins.get("mdlzork"):
        problems.append("sources.game_files.commit is not the mdlzork pin")
    raw = git_show(root, rev, GAME_MANIFEST_REL)
    if raw is None:
        problems.append(f"{GAME_MANIFEST_REL} cannot be read at {rev}")
    else:
        commit, entries = parse_game_manifest(raw.decode("utf-8", "replace"))
        if commit != g["commit"]:
            problems.append(f"{GAME_MANIFEST_REL} is for commit {commit}, the manifest names "
                            f"{g['commit']}")
        declared = [(f["name"], f["sha256"]) for f in g["files"]]
        if entries != declared:
            problems.append(f"sources.game_files.files differ from {GAME_MANIFEST_REL} "
                            "(names, order or SHA-256)")

    b = man["m4_baseline"]
    r5_id = None
    if not commit_exists(root, b["commit"]):
        problems.append(f"the M4 baseline commit {b['commit'][:12]} is not in the local "
                        "history (a shallow clone cannot qualify a release)")
    else:
        if not is_ancestor(root, b["commit"], rev):
            problems.append(f"the M4 baseline commit {b['commit'][:12]} is not an ancestor "
                            f"of {rev}")
        for rel in (b["manifest"], b["record"]):
            if git_show(root, b["commit"], rel) != git_show(root, rev, rel) or \
                    git_show(root, rev, rel) is None:
                problems.append(f"{rel} differs from the M4 baseline commit "
                                f"{b['commit'][:12]} (the M4 manifest and record are never "
                                "edited, ADR-0066)")
    tag = git(root, "rev-parse", "-q", "--verify", f"refs/tags/{b['tag']}^{{commit}}")
    if tag is None:
        (problems if require_tag else notes).append(
            f"tag {b['tag']} is not available locally"
            + ("" if require_tag else "; the baseline is checked by its commit"))
    elif tag != b["commit"]:
        problems.append(f"tag {b['tag']} is {tag[:12]}, the manifest names {b['commit'][:12]}")
    if b["manifest"] != M4_MANIFEST_REL:
        problems.append(f"m4_baseline.manifest must be {M4_MANIFEST_REL}")
    m4man = _json_at(root, rev, M4_MANIFEST_REL)
    if not isinstance(m4man, dict):
        problems.append(f"{M4_MANIFEST_REL} cannot be read at {rev}")
    else:
        r5 = m4_r5_requirement(m4man)
        if len(r5) != 1:
            problems.append(f"{M4_MANIFEST_REL} must declare exactly one R5 requirement")
        else:
            r5_id = str(r5[0]["id"])
            if r5[0].get("maintainer_record") != b["record"]:
                problems.append(f"m4_baseline.record {b['record']} is not the R5 record "
                                f"{r5[0].get('maintainer_record')}")
    rec = git_show(root, rev, b["record"])
    if rec is not None:
        vals = m4._field_values(m4._visible_text(rec.decode("utf-8", "replace")),
                                "Reviewed commit")
        if vals != [b["record_reviewed_commit"]]:
            problems.append(f"the M4 record's 'Reviewed commit:' is {vals}, the manifest "
                            f"names {b['record_reviewed_commit']}")
    for d in man["permitted_deviations"]:
        if git_entry(root, rev, d["reference"]) is None:
            problems.append(f"permitted deviation {d['id']} cites {d['reference']}, which "
                            f"does not exist at {rev}")
    return problems, notes, r5_id


# --------------------------------------------------------------------------
# The two M4 rules (pure; judged from m4_check's JSON report)

def _expect(report: dict, path: tuple, value, problems: list[str]) -> None:
    cur = report
    for k in path:
        cur = cur.get(k) if isinstance(cur, dict) else None
    if cur != value or isinstance(cur, bool) != isinstance(value, bool):
        problems.append(f"{'.'.join(path)} is {cur!r}, expected {value!r}")


def _m4_common_problems(report, head: str, target: str, per_prefix: bool,
                        require_accepted: bool, exit_code: int,
                        target_timeout: float) -> list[str]:
    if not isinstance(report, dict):
        return ["the m4_check report is missing or not a JSON object"]
    problems: list[str] = []
    tt = (report.get("mode") or {}).get("target_timeout_s") if isinstance(
        report.get("mode"), dict) else None
    if not isinstance(tt, (int, float)) or isinstance(tt, bool) or \
            float(tt) != float(target_timeout):
        problems.append(f"mode.target_timeout_s is {tt!r}, expected {target_timeout!r} "
                        f"(the check's {M4_TIMEOUT_KEY})")
    _expect(report, ("schema_version",), 1, problems)
    _expect(report, ("target",), target, problems)
    for k, v in (("scenarios_only", False), ("per_prefix", per_prefix),
                 ("require_accepted", require_accepted), ("skip", [])):
        _expect(report, ("mode", k), v, problems)
    _expect(report, ("git_commit",), head, problems)
    _expect(report, ("git_worktree_dirty",), False, problems)
    _expect(report, ("manifest_completeness", "status"), PASS, problems)
    _expect(report, ("exit_code",), exit_code, problems)
    _expect(report, ("regression_result",), "OK", problems)
    checks = report.get("checks")
    if not isinstance(checks, list) or not checks:
        problems.append("the report lists no executed checks")
    else:
        bad = [f"{c.get('name')} {c.get('status')}" for c in checks
               if not isinstance(c, dict) or c.get("status") != PASS]
        if bad:
            problems.append("declared checks not PASS: " + ", ".join(bad))
    terms = report.get("terms") if isinstance(report.get("terms"), dict) else {}
    for t in M4_TECHNICAL_TERMS:
        st = (terms.get(t) or {}).get("status") if isinstance(terms.get(t), dict) else None
        if st != PASS:
            problems.append(f"{t} is {st}, not PASS")
    return problems


def m4_check_report_problems(report, head: str, target_timeout: float) -> list[str]:
    """`make m4-check`: exit 0, every declared check run and PASS, the four
    technical terms PASS (M4_ACCEPTED is not judged here), under the declared
    per-target timeout."""
    return _m4_common_problems(report, head, "make m4-check", False, False, 0,
                               target_timeout)


BINDING_REASON = ("{r5}: maintainer record {record}: files other than the record, the "
                  "manifest and documentation changed since the reviewed commit {sha}: ")


def is_m4_binding_reason(reason, r5_id: str, record: str, reviewed: str) -> bool:
    """The one M4_ACCEPTED reason a release accepts: the R5 record's revision
    binding (scripts/m4_check.py revision_binding_problems), naming the
    record's own reviewed commit and at least one changed path."""
    prefix = BINDING_REASON.format(r5=r5_id, record=record, sha=reviewed[:12])
    return isinstance(reason, str) and reason.startswith(prefix) and \
        bool(reason[len(prefix):].strip())


def m4_accept_report_problems(report, head: str, r5_id: str, record: str,
                              reviewed: str, target_timeout: float) -> list[str]:
    """`make m4-accept` on a release commit (ADR-0066): exit 3, every declared
    check and the per-prefix protocol PASS, the four technical terms PASS and
    M4_ACCEPTED NOT YET for exactly one reason, the M4 revision binding. Any
    other unmet M4 requirement (a missing or malformed record, a dirty tree, a
    hidden index flag, an overridden MAKE, a changed M4 manifest, ...) fails."""
    problems = _m4_common_problems(report, head, "make m4-accept", True, True, 3,
                                   target_timeout)
    if not isinstance(report, dict):
        return problems
    names = [c.get("name") for c in report.get("checks") or [] if isinstance(c, dict)]
    if PER_PREFIX_TARGET not in names:
        problems.append(f"the per-prefix protocol ({PER_PREFIX_TARGET}) did not run")
    _expect(report, ("milestone_acceptance",), NOT_YET, problems)
    acc = (report.get("terms") or {}).get("M4_ACCEPTED") if isinstance(
        report.get("terms"), dict) else None
    if not isinstance(acc, dict) or acc.get("status") != NOT_YET:
        problems.append("M4_ACCEPTED is "
                        f"{acc.get('status') if isinstance(acc, dict) else None}, expected "
                        "NOT YET (on a release commit the M4 revision binding is unmet)")
        return problems
    reasons = acc.get("reasons")
    if not isinstance(reasons, list) or not reasons:
        problems.append("M4_ACCEPTED is NOT YET without a stated reason")
        return problems
    others = [r for r in reasons if not is_m4_binding_reason(r, r5_id, record, reviewed)]
    if others:
        problems.append("M4_ACCEPTED has unmet requirements other than the revision "
                        "binding: " + " | ".join(map(str, others)))
    if len(reasons) - len(others) != 1:
        problems.append(f"expected exactly one revision-binding reason, found "
                        f"{len(reasons) - len(others)}")
    return problems


# --------------------------------------------------------------------------
# Toolchain

def detect_toolchain() -> dict:
    racket = shutil.which("racket")
    version = vm = banner = None
    if racket:
        try:
            r = subprocess.run([racket, "-e", "(display (version)) (display \" \") "
                                "(display (system-type 'vm))"],
                               capture_output=True, text=True, timeout=120)
            if r.returncode == 0 and len(r.stdout.split()) == 2:
                version, raw_vm = r.stdout.split()
                vm = VMS.get(raw_vm, raw_vm)
            b = subprocess.run([racket, "--version"], capture_output=True, text=True,
                               timeout=120)
            banner = b.stdout.strip() if b.returncode == 0 else None
        except (OSError, subprocess.TimeoutExpired):
            pass
    gv = None
    try:
        g = subprocess.run(["git", "--version"], capture_output=True, text=True, timeout=60)
        gv = g.stdout.strip() if g.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        pass
    ci = {k: os.environ[k] for k in ("GITHUB_RUN_ID", "GITHUB_WORKFLOW", "GITHUB_JOB",
                                     "GITHUB_SHA", "GITHUB_REPOSITORY") if k in os.environ}
    return {"racket": racket, "racket_version": version, "racket_vm": vm,
            "racket_banner": banner, "python": sys.version.split()[0],
            "python_executable": sys.executable, "git": gv,
            "os": host_platform.system().lower(), "arch": host_platform.machine(),
            "github_actions": os.environ.get("GITHUB_ACTIONS") == "true", "ci": ci}


def toolchain_problems(plat: dict, tc) -> list[str]:
    if not isinstance(tc, dict):
        return ["no toolchain record"]
    problems = []
    for key in ("racket_version", "racket_vm", "os", "arch"):
        if tc.get(key) != plat.get(key):
            problems.append(f"{key} is {tc.get(key)!r}; platform {plat.get('id')} "
                            f"requires {plat.get(key)!r}")
    want_ci = plat.get("runner") == "github-actions"
    if tc.get("github_actions") is not want_ci:
        problems.append(f"platform {plat.get('id')} runs on {plat.get('runner')}, but "
                        f"GITHUB_ACTIONS is {'' if tc.get('github_actions') else 'not '}set")
    for key in ("python", "git"):
        if not tc.get(key):
            problems.append(f"{key} version unknown")
    return problems


def ci_problems(plat: dict, tc, commit) -> list[str]:
    """A GitHub Actions platform's report names its run, so the maintainer can
    look it up: GITHUB_RUN_ID, GITHUB_REPOSITORY, and GITHUB_SHA equal to the
    qualified commit."""
    if plat.get("runner") != "github-actions":
        return []
    ci = tc.get("ci") if isinstance(tc, dict) else None
    ci = ci if isinstance(ci, dict) else {}
    problems = []
    run = ci.get("GITHUB_RUN_ID")
    if not isinstance(run, str) or not run.isdigit():
        problems.append("GITHUB_RUN_ID is missing (a CI qualification names its run)")
    repo = ci.get("GITHUB_REPOSITORY")
    if not isinstance(repo, str) or not repo.strip():
        problems.append("GITHUB_REPOSITORY is missing")
    if ci.get("GITHUB_SHA") != commit:
        problems.append(f"GITHUB_SHA is {ci.get('GITHUB_SHA')!r}, not the qualified commit "
                        f"{commit}")
    return problems


# --------------------------------------------------------------------------
# check

def out_dir_rel(version: str, pid: str) -> str:
    return f"artifacts/release-check/{version}/{pid}"


def m4_report_rel(out_rel: str, cid: str) -> str:
    """Each M4 check gets its own directory: m4_check writes its per-target
    logs next to its report, so m4-check and m4-accept must not share one."""
    return f"{out_rel}/{cid}/m4-check.json"


def planned_command(check: dict, py: str, racket: str, out_rel: str) -> list[str]:
    """The exact argv of an active check. make reads only ./Makefile (never a
    GNUmakefile or makefile) and gets the interpreter paths pinned."""
    if "argv" in check:
        return list(check["argv"])
    cmd = ["make", "-f", "Makefile", "--no-print-directory", f"PYTHON={py}",
           f"RACKET={racket}"]
    if check["kind"] in M4_KINDS:
        # Overrides any M4_CHECK_ARGS from the environment (which could add
        # --skip); the m4-accept recipe's own --report is superseded by this one.
        cmd.append(f"M4_CHECK_ARGS=--report {m4_report_rel(out_rel, check['id'])} "
                   f"--target-timeout {format(check[M4_TIMEOUT_KEY], 'g')}")
    return cmd + [check["make"]]


def expected_text(check: dict) -> str:
    return {"command": "exit 0",
            "m4-check": "exit 0; the four technical terms PASS (m4_check report)",
            "m4-accept": "make exit 2 (recipe exit 3); M4_ACCEPTED NOT YET for the M4 "
                         "revision binding only (m4_check report)"}[check["kind"]]


def run_command(root: Path, name: str, command: list[str], timeout: float,
                logs: Path) -> dict:
    logs.mkdir(parents=True, exist_ok=True)
    log = logs / f"{name}.log"
    start = time.monotonic()
    with log.open("w", encoding="utf-8") as fh:
        fh.write(f"$ {' '.join(command)}\n")
        fh.flush()
        code: int | None = None
        try:
            proc = subprocess.Popen(command, cwd=root, stdout=fh, stderr=subprocess.STDOUT,
                                    env=m4.child_env(), start_new_session=True)
        except OSError as e:
            fh.write(f"\ncannot run: {e}\n")
            proc = None
        if proc is not None:
            try:
                code = proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                fh.write(f"\nTIMEOUT after {timeout} s\n")
            finally:
                # The whole group: a timed-out check leaves no grandchild
                # running, and neither does a finished one.
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError):
                    pass
                proc.wait()
        fh.write(f"[exit {code}]\n")
    return {"exit_code": code, "duration_s": round(time.monotonic() - start, 1),
            "log": log.relative_to(root).as_posix() if log.is_relative_to(root) else str(log)}


MAKE_ERROR_3 = re.compile(r"\[[^\]\n]*\bm4-accept\] Error 3$", re.M)


def judge(check: dict, code: int | None, report, head: str, ctx: dict,
          log_text: str = "") -> list[str]:
    """Why an executed check is not PASS (empty: PASS)."""
    kind = check["kind"]
    if code is None:
        return ["did not finish (timeout or could not start)"]
    if kind == "command":
        return [] if code == 0 else [f"exit {code}"]
    if kind == "m4-check":
        problems = [] if code == 0 else [f"make exit {code}, expected 0"]
        return problems + m4_check_report_problems(report, head, check[M4_TIMEOUT_KEY])
    problems = [] if code == 2 else [f"make exit {code}, expected 2 (recipe exit 3)"]
    if not MAKE_ERROR_3.search(log_text):
        # The report alone could have been written before a later crash.
        problems.append("the log lacks make's `[... m4-accept] Error 3` line (GNU make, "
                        "English messages)")
    return problems + m4_accept_report_problems(report, head, ctx["r5_id"], ctx["record"],
                                                ctx["reviewed"], check[M4_TIMEOUT_KEY])


def overall(results: list[str]) -> str:
    if FAIL in results:
        return FAIL
    if any(r != PASS for r in results) or not results:
        return NOT_RUN
    return PASS


def _load_manifest(root: Path, version: str, rev: str | None) -> tuple[dict | None, list[str]]:
    rel = f"{version_dir(version)}/{MANIFEST_NAME}"
    if rev is None:
        p = root / rel
        raw = p.read_bytes() if p.is_file() else None
    else:
        raw = git_show(root, rev, rel)
    if raw is None:
        return None, [f"{rel} does not exist" + (f" at {rev}" if rev else "")]
    try:
        man = strict_json(raw.decode("utf-8"))
    except (UnicodeError, ValueError) as e:
        return None, [f"{rel} is not valid JSON: {e}"]
    return man, manifest_problems(man, version)


def untracked_problems(root: Path, rel_dir: str) -> list[str]:
    """Untracked files can change what a check runs (a new test file, a
    GNUmakefile). Refused: every untracked file git does not ignore, except
    qualification reports of this version (outputs, never read by a check),
    and an untracked GNUmakefile or makefile even when ignored."""
    problems = []
    raw = _git(root, "status", "--porcelain", "--untracked-files=all")
    if raw is None:
        return ["git status is unavailable; untracked files cannot be ruled out"]
    qprefix = f"{rel_dir}/{QUAL_DIR}/"
    untracked = [ln[3:] for ln in raw.decode("utf-8", "replace").splitlines()
                 if ln.startswith("?? ")]
    untracked = [u for u in untracked if not (u.startswith(qprefix) and u.endswith(".json")
                                              and "/" not in u[len(qprefix):])]
    if untracked:
        problems.append("untracked files that git does not ignore: "
                        + ", ".join(untracked[:8]) + (" ..." if len(untracked) > 8 else ""))
    for name in ("GNUmakefile", "makefile"):
        p = root / name
        if not (p.exists() or p.is_symlink()):
            continue
        try:
            if (root / "Makefile").exists() and os.path.samefile(p, root / "Makefile"):
                continue   # a case-insensitive file system
        except OSError:
            pass
        if git(root, "ls-files", "--error-unmatch", "--", name) is None:
            problems.append(f"an untracked {name} exists (make would prefer it to Makefile)")
    return problems


def destination_is_linked(root: Path, dest: Path) -> bool:
    cur = dest
    while cur != root and root in cur.parents:
        if cur.is_symlink():
            return True
        cur = cur.parent
    return False


def run_check(root: Path, version: str, pid: str, keep_going: bool = False,
              dry_run: bool = False, log=print) -> int:
    rel_dir = version_dir(version)
    if not (root / rel_dir).is_dir():
        log(f"release-check: no release directory {rel_dir}")
        return EXIT_USAGE
    man, problems = _load_manifest(root, version, None)
    if man is None or problems:
        for p in problems:
            log(f"release-check: manifest: {p}")
        log("release-check: refused (invalid manifest); no report written")
        return EXIT_INVALID
    plat = platform_by_id(man, pid)
    if plat is None:
        log(f"release-check: platform {pid!r} is not declared; declared: "
            + ", ".join(p["id"] for p in man["platforms"]))
        return EXIT_USAGE

    pre: list[str] = []
    head = git(root, "rev-parse", "HEAD")
    if not head:
        pre.append("git cannot name HEAD; a qualification is bound to a commit")
    pre += tree_problems(root)
    committed, _ = _load_manifest(root, version, "HEAD") if head else (None, [])
    if committed != man:
        pre.append("the manifest is not committed at HEAD as it is in the working tree")
    if os.environ.get("MAKE"):
        pre.append("MAKE is overridden in the environment; qualification uses the plain make")
    pre += untracked_problems(root, rel_dir)
    dest = root / rel_dir / QUAL_DIR / f"{pid}.json"
    if destination_is_linked(root, dest):
        pre.append(f"the report destination {dest.relative_to(root).as_posix()} or a "
                   "directory above it is a symbolic link")
    notes: list[str] = []
    r5_id = None
    if head:
        rp, notes, r5_id = repo_problems(root, man, "HEAD", require_tag=False)
        pre += rp
    tc = detect_toolchain()
    pre += toolchain_problems(plat, tc)
    pre += ci_problems(plat, tc, head)
    racket = tc.get("racket")
    if not racket:
        pre.append("racket is not on PATH")
    elif "RACKET" in os.environ and os.environ["RACKET"] != racket:
        pre.append(f"RACKET is set in the environment to {os.environ['RACKET']!r}, not the "
                   f"racket on PATH ({racket}); qualification pins RACKET to the latter")
    for n in notes:
        log(f"release-check: note: {n}")
    if pre:
        for p in pre:
            log(f"release-check: precondition: {p}")
        log("release-check: refused; nothing run, no report written")
        return EXIT_INVALID

    checks = checks_by_id(man)
    out_rel = out_dir_rel(version, pid)
    py = tc["python_executable"]
    if dry_run:
        log(f"release-check: plan for {version} on {pid} at {head[:12]} (dry run, nothing "
            "executed or written):")
        for cid in plat["checks"]:
            c = checks[cid]
            what = (" ".join(planned_command(c, py, racket, out_rel))
                    if c["status"] == "active"
                    else f"NOT RUN ({c['status']}: {c['reason']})")
            log(f"release-check:   {cid:20} {what}")
        return EXIT_NOT_YET

    ctx = {"r5_id": r5_id, "record": man["m4_baseline"]["record"],
           "reviewed": man["m4_baseline"]["record_reviewed_commit"]}
    logs = root / out_rel / "logs"
    entries: list[dict] = []
    stop = None
    for cid in plat["checks"]:
        c = checks[cid]
        entry = {"id": cid, "category": c["category"], "kind": c.get("kind"),
                 "command": None, "timeout_s": c.get("timeout_s"),
                 "expected": expected_text(c) if c["status"] == "active" else None,
                 "exit_code": None, "result": NOT_RUN, "reason": None, "log": None,
                 "duration_s": None, "m4_report": None}
        if c["status"] != "active":
            entry["reason"] = f"{c['status']}: {c['reason']}"
        else:
            cmd = planned_command(c, py, racket, out_rel)
            entry["command"] = cmd
            if stop:
                entry["reason"] = stop
            else:
                report_path = None
                if c["kind"] != "command":
                    report_path = root / m4_report_rel(out_rel, cid)
                    report_path.unlink(missing_ok=True)  # never judge a stale report
                log(f"release-check: running {cid}: {' '.join(cmd)}")
                ran = run_command(root, cid, cmd, float(c["timeout_s"]), logs)
                entry.update(ran)
                report = None
                if report_path is not None:
                    try:
                        report = strict_json(report_path.read_text(encoding="utf-8"))
                    except (OSError, ValueError):
                        report = None
                    entry["m4_report"] = {
                        "path": report_path.relative_to(root).as_posix(),
                        "sha256": (sha256_bytes(report_path.read_bytes())
                                   if report_path.is_file() else None)}
                try:
                    log_text = (root / ran["log"]).read_text(encoding="utf-8",
                                                             errors="replace")
                except OSError:
                    log_text = ""
                why = judge(c, ran["exit_code"], report, head, ctx, log_text)
                entry["result"] = FAIL if why else PASS
                entry["reason"] = "; ".join(why) or None
                if why and not keep_going:
                    stop = f"not run: {cid} failed (rerun with --keep-going to continue)"
        log(f"release-check: {cid:20} {entry['result']:8} exit={entry['exit_code']} "
            f"{entry['reason'] or ''}")
        entries.append(entry)

    post = tree_problems(root)
    if git(root, "rev-parse", "HEAD") != head:
        post.append("HEAD moved during the run")
    result = overall([e["result"] for e in entries])
    if post:
        result = FAIL
        for p in post:
            log(f"release-check: after the run: {p}")
    report = {
        "schema_version": REPORT_SCHEMA_VERSION,
        "kind": "release-qualification",
        "version": version,
        "platform": plat,
        "required": plat["required"],
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "commit": head,
        "tree": git(root, "rev-parse", f"{head}^{{tree}}"),
        "manifest": {"path": f"{rel_dir}/{MANIFEST_NAME}",
                     "sha256": sha256_bytes(git_show(root, head, f"{rel_dir}/{MANIFEST_NAME}"))},
        "toolchain": tc,
        "checks": entries,
        "artifacts": {},
        "result": result,
        "exit_policy": "0: every check PASS; 1: a check FAILed or a precondition failed; "
                       "2: usage; 3: no FAIL but a check NOT RUN (never a qualification)",
        "claim": "technical result of this commit on this configuration only; release "
                 "acceptance is the maintainer's committed record (make release-accept)",
    }
    if post:
        report["checks"].append({"id": "post-run-integrity", "category": "regression",
                                 "kind": None, "command": None, "timeout_s": None,
                                 "expected": "tracked tree clean, HEAD unchanged",
                                 "exit_code": None, "result": FAIL, "reason": "; ".join(post),
                                 "log": None, "duration_s": None, "m4_report": None})
    text = json.dumps(report, indent=2) + "\n"
    if destination_is_linked(root, dest):
        log(f"release-check: refused to write {dest.relative_to(root).as_posix()}: it or a "
            "directory above it became a symbolic link during the run")
        return EXIT_INVALID
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text(text, encoding="utf-8")
    (root / out_rel).mkdir(parents=True, exist_ok=True)
    (root / out_rel / "qualification.json").write_text(text, encoding="utf-8")
    code = {PASS: EXIT_OK, FAIL: EXIT_INVALID}.get(result, EXIT_NOT_YET)
    log(f"release-check: {version} on {pid} at {head[:12]}: {result}; report "
        f"{dest.relative_to(root).as_posix()}; exit {code}")
    return code


# --------------------------------------------------------------------------
# accept

def report_problems(root: Path, report, man: dict, plat: dict) -> list[str]:
    """A committed qualification report's form and binding (not its result)."""
    problems: list[str] = []
    if not _keys(report, REPORT_KEYS, set(), "report", problems):
        return problems
    if report.get("schema_version") != REPORT_SCHEMA_VERSION:
        problems.append(f"schema_version is {report.get('schema_version')!r}")
    if report.get("kind") != "release-qualification":
        problems.append("kind is not release-qualification")
    if report.get("version") != man["version"]:
        problems.append(f"version is {report.get('version')!r}")
    if report.get("platform") != plat:
        problems.append("its platform entry differs from the manifest's")
    if report.get("required") is not plat["required"]:
        problems.append("its required flag differs from the manifest's")
    commit = report.get("commit")
    if not isinstance(commit, str) or not SHA1_RE.fullmatch(commit):
        problems.append("commit is not a 40-hex SHA")
        return problems
    if not commit_exists(root, commit):
        problems.append(f"commit {commit[:12]} is not in this repository")
        return problems
    if report.get("tree") != git(root, "rev-parse", f"{commit}^{{tree}}"):
        problems.append(f"tree is not the tree of commit {commit[:12]}")
    mrel = f"{version_dir(man['version'])}/{MANIFEST_NAME}"
    at_commit = git_show(root, commit, mrel)
    if report.get("manifest") != {"path": mrel, "sha256": sha256_bytes(at_commit)
                                  if at_commit is not None else None} or at_commit is None:
        problems.append(f"its manifest record does not match {mrel} at {commit[:12]}")
    tc = report.get("toolchain")
    problems += [f"toolchain: {p}" for p in toolchain_problems(plat, tc)]
    problems += [f"toolchain: {p}" for p in ci_problems(plat, tc, commit)]
    tc = tc if isinstance(tc, dict) else {}
    py, racket = tc.get("python_executable"), tc.get("racket")
    if not isinstance(py, str) or not isinstance(racket, str):
        problems.append("toolchain: python_executable or racket path missing")
    out_rel = out_dir_rel(man["version"], plat["id"])
    checks = report.get("checks")
    declared = checks_by_id(man)
    if not isinstance(checks, list) or [c.get("id") if isinstance(c, dict) else None
                                        for c in checks] != plat["checks"]:
        problems.append("its checks are not exactly the platform's checks in order")
        return problems
    for c in checks:
        if not _keys(c, REPORT_CHECK_KEYS, set(), f"check {c.get('id')}", problems):
            continue
        d = declared[c["id"]]
        if c.get("result") not in (PASS, FAIL, NOT_RUN):
            problems.append(f"check {c['id']}: result {c.get('result')!r}")
        if c.get("category") != d["category"] or c.get("kind") != d.get("kind"):
            problems.append(f"check {c['id']}: category or kind differs from the manifest")
        if d["status"] != "active" and c.get("result") != NOT_RUN:
            problems.append(f"check {c['id']} is {d['status']} in the manifest; a report "
                            "cannot run or pass it")
        if d["status"] == "active" and isinstance(py, str) and isinstance(racket, str):
            if c.get("command") != planned_command(d, py, racket, out_rel):
                problems.append(f"check {c['id']}: command is not the planned command")
        elif d["status"] != "active" and c.get("command") is not None:
            problems.append(f"check {c['id']}: a pending check has no command")
        if c.get("result") == PASS:
            want = 2 if d.get("kind") == "m4-accept" else 0
            if c.get("exit_code") != want:
                problems.append(f"check {c['id']}: PASS with exit {c.get('exit_code')!r}, "
                                f"expected {want}")
            if d.get("kind") in M4_KINDS:
                mr = c.get("m4_report")
                if not isinstance(mr, dict) or mr.get("path") != m4_report_rel(
                        out_rel, c["id"]) or not isinstance(mr.get("sha256"), str) or \
                        not SHA256_RE.fullmatch(mr["sha256"]):
                    problems.append(f"check {c['id']}: PASS without its m4_check report "
                                    "path and SHA-256")
    if report.get("result") != overall([c.get("result") for c in checks]):
        problems.append(f"result {report.get('result')!r} does not follow from its checks")
    if report.get("artifacts") != {}:
        problems.append("it records artifacts, but the manifest declares none")
    return problems


def _normalize_record(text: str, version: str) -> str:
    return " ".join(text.replace(version, "<VERSION>").split())


def render_template(man: dict) -> str:
    v = man["version"]
    lines = [
        f"{TEMPLATE_MARKER}: generated by `python scripts/release_check.py template "
        f"--version {v}` from release-manifest.json. It never counts as a record: `make "
        "release-accept` refuses this file, and any record that keeps this line or a "
        "placeholder line. -->",
        f"# Maintainer record: release candidate {v} (TEMPLATE)",
        "",
        "Written and committed by the maintainer only (ADR-0066); an agent never fills it",
        "in. To accept the candidate, copy this file to `MAINTAINER-RECORD.md` in this",
        "directory, delete the first line, and replace every parenthesised placeholder.",
        "The reviewed commit is the commit every qualification report names; commit the",
        "record on a descendant that changes nothing outside `qualification/`,",
        "`TECHNICAL-REPORT.md`, `SHA256SUMS`, `PROVENANCE.json` and this record.",
        "",
        f"Version: {v}",
        "Reviewed commit: (40-hex SHA named by every qualification report)",
        "Decision: (ACCEPTED, or REJECTED with the reason under Notes)",
        "Accepted by: (maintainer name)",
        "Date: (YYYY-MM-DD)",
        "Limitations acknowledged: (yes, after reading LIMITATIONS.md)",
        "",
        "## Platform results",
        "",
    ]
    for p in man["platforms"]:
        need = "required" if p["required"] else "reported, not required"
        run = (", then the GitHub Actions run as `run <run id>`"
               if p["runner"] == "github-actions" else "")
        lines.append(f"- {p['id']} ({need}): (PASS, FAIL or NOT RUN, as in "
                     f"qualification/{p['id']}.json{run})")
    lines += ["", "## Notes", "",
              "(Conditions, accepted deviations beyond LIMITATIONS.md, or the reason for a "
              "rejection.)", ""]
    return "\n".join(lines)


def _placeholder_lines(template: str) -> set[str]:
    return {ln.strip() for ln in template.splitlines() if re.search(r"\(.*\)\s*$", ln)
            and ("(" in ln.split(":", 1)[-1])}


def is_draft(text: str) -> bool:
    """The draft marker, a `Status:` line saying draft, or a first H1 heading
    containing the word draft (later headings may mention drafts)."""
    if DRAFT_MARKER in text:
        return True
    if any(re.search(r"\bdraft\b", v, re.I) for v in m4._field_values(text, "Status")):
        return True
    h1 = next((ln for ln in text.splitlines() if re.match(r"^#[ \t]", ln)), "")
    return bool(re.search(r"\bdraft\b", h1, re.I))


RESULT_WORDS = re.compile(r"\b(PASS|FAIL|NOT RUN|NOT YET)\b")
HIDDEN = ("<!--", "-->", "```", "~~~")


def citation_ok(line: str, pid: str, result: str, run: str | None) -> bool:
    """`- <pid> (optional note): RESULT ...`: the result word first and no
    other result word; a CI platform's line also names `run <id>` and no
    other run."""
    m = re.fullmatch(rf"-[ \t]+{re.escape(pid)}(?:[ \t]+\([^()\n]*\))?:[ \t]+(?P<rest>.*)",
                     line.rstrip())
    if not m:
        return False
    rest = m.group("rest")
    if RESULT_WORDS.findall(rest) != [result] or not rest.startswith(result):
        return False
    if run is not None and re.findall(r"\brun (\d+)\b", rest) != [run]:
        return False
    return True


def record_problems(raw: str, man: dict, template: str, others: dict[str, str],
                    cited: dict) -> tuple[list[str], str | None]:
    """Form of MAINTAINER-RECORD.md (pure). `others` maps another version to
    its record text; `cited` maps each platform with a committed report to its
    result, or to (result, CI run id or None). Returns (problems, the record's
    reviewed commit or None)."""
    version = man["version"]
    raw = raw.replace("\r\n", "\n")
    if TEMPLATE_MARKER in raw or _normalize_record(raw, version) == \
            _normalize_record(template, version):
        return ["it is the template (MAINTAINER-RECORD-TEMPLATE.md), not a record"], None
    if is_draft(raw):
        return ["it is marked as a draft; a draft is never the maintainer record"], None
    for other_version, other in others.items():
        theirs = _normalize_record(other, other_version)
        if theirs in (_normalize_record(raw, version), _normalize_record(raw, other_version)):
            return [f"it is a copy of the {other_version} record; each version needs its "
                    "own"], None
    hidden = [h for h in HIDDEN if h in raw]
    if hidden:
        # Read as rendered, simply: no HTML comments and no code fences at all,
        # so nothing can hide or fake a field.
        return ["it contains HTML comments or code fences (" + ", ".join(hidden) + "); a "
                "record may contain neither"], None
    text = raw
    problems: list[str] = []
    stale = sorted(ln for ln in _placeholder_lines(template)
                   if ln in {x.strip() for x in text.splitlines()})
    if stale:
        problems.append("it still contains template placeholder lines: " + " | ".join(stale))

    def one(name: str) -> str | None:
        values = m4._field_values(text, name)
        if len(values) != 1:
            problems.append(f"needs exactly one '{name}:' line (found {len(values)})")
            return None
        v = values[0]
        if not v or (v.startswith("(") and v.endswith(")")):
            problems.append(f"'{name}:' is empty or a placeholder")
            return None
        return v

    if (v := one("Version")) is not None and v != version:
        problems.append(f"'Version:' is {v!r}, this directory is {version}")
    sha = one("Reviewed commit")
    if sha is not None and not SHA1_RE.fullmatch(sha):
        problems.append("'Reviewed commit:' is not a 40-hex commit SHA")
        sha = None
    if (v := one("Decision")) is not None and v != "ACCEPTED":
        problems.append(f"'Decision:' is {v!r}, not ACCEPTED")
    one("Accepted by")
    if (v := one("Date")) is not None:
        try:
            datetime.strptime(v, "%Y-%m-%d")
        except ValueError:
            problems.append(f"'Date:' {v!r} is not a valid YYYY-MM-DD date")
    if (v := one("Limitations acknowledged")) is not None and v != "yes":
        problems.append(f"'Limitations acknowledged:' is {v!r}, not yes")
    for sec in RECORD_SECTIONS:
        m = re.search(rf"^##[ \t]+{re.escape(sec)}[ \t]*\n(?P<body>.*?)(?=^##[ \t]|\Z)",
                      text, re.M | re.S)
        if not m or not m.group("body").strip():
            problems.append(f"missing or empty section '## {sec}'")
            continue
        body = m.group("body").splitlines()
        for pid, value in sorted(cited.items()):
            result, run = value if isinstance(value, tuple) else (value, None)
            mine = [ln for ln in body
                    if re.match(rf"^-[ \t]+{re.escape(pid)}(?![A-Za-z0-9._-])", ln)]
            if len(mine) != 1 or not citation_ok(mine[0], pid, result, run):
                want = result + (f", run {run}" if run else "")
                problems.append(f"'## {sec}' does not cite {pid} as {want} (one line "
                                f"'- {pid} (note): {want}', from its qualification report)")
    return problems, sha


ABSENT, BAD, OK = "absent", "bad", "ok"


def committed_text(root: Path, rel: str, problems: list[str],
                   what: str) -> tuple[str, str | None]:
    """A regular file committed at HEAD, never a symbolic link (in the commit
    or in the working tree), as UTF-8 text: (ABSENT|BAD|OK, text). A BAD file
    has its problem appended."""
    entry = git_entry(root, "HEAD", rel)
    if entry is None:
        if (root / rel).is_symlink():
            problems.append(f"{what} {rel} is a symbolic link (and not committed)")
            return BAD, None
        return ABSENT, None
    if entry[0] == "120000" or (root / rel).is_symlink():
        problems.append(f"{what} {rel} is a symbolic link")
        return BAD, None
    if entry[1] != "blob":
        problems.append(f"{what} {rel} is not a file")
        return BAD, None
    raw = git_show(root, "HEAD", rel)
    try:
        return OK, raw.decode("utf-8") if raw is not None else ""
    except UnicodeError:
        problems.append(f"{what} {rel} is not UTF-8")
        return BAD, None


def run_accept(root: Path, version: str, log=print) -> int:
    rel_dir = version_dir(version)
    refused: list[str] = []
    missing: list[str] = []
    # A version without a directory is a usage error, decided without git
    # (the repository may not even be readable as a git checkout).
    if not (root / rel_dir).is_dir():
        log(f"release-accept: no release directory {rel_dir}")
        return EXIT_USAGE
    if git(root, "rev-parse", "HEAD") is None:
        log("release-accept: refused: git cannot name HEAD")
        return EXIT_INVALID
    man, problems = _load_manifest(root, version, "HEAD")
    if man is None or problems:
        for p in problems:
            log(f"release-accept: refused: manifest: {p}")
        return EXIT_INVALID
    refused += tree_problems(root)
    rp, notes, _ = repo_problems(root, man, "HEAD", require_tag=True)
    refused += rp
    if man["artifacts"]:
        refused.append("the manifest declares artifacts, but artifact rebuild and checksum "
                       "verification are not implemented until packaging (Stage F); this "
                       "validator cannot accept them")

    # Qualification reports, read from HEAD.
    qdir = f"{rel_dir}/{QUAL_DIR}"
    files = git_dir_files(root, "HEAD", qdir) or {}
    plats = {p["id"]: p for p in man["platforms"]}
    for path, mode in sorted(files.items()):
        name = path[len(qdir) + 1:]
        if not (name.endswith(".json") and name[:-5] in plats):
            refused.append(f"{path} is not the report of a declared platform")
        elif mode == "120000":
            refused.append(f"{path} is a symbolic link")
    commits: dict[str, str] = {}
    cited: dict[str, tuple] = {}
    for pid, plat in plats.items():
        rel = f"{qdir}/{pid}.json"
        state, text = committed_text(root, rel, refused, "report")
        if state == ABSENT and plat["required"]:
            missing.append(f"no committed qualification report for required platform "
                           f"{pid} ({rel})")
        if state != OK:
            continue
        try:
            report = strict_json(text)
        except ValueError as e:
            refused.append(f"{rel} is not valid JSON: {e}")
            continue
        rprob = report_problems(root, report, man, plat)
        if rprob:
            refused += [f"{rel}: {p}" for p in rprob]
            continue
        commits[pid] = report["commit"]
        cited[pid] = (report["result"],
                      report["toolchain"]["ci"]["GITHUB_RUN_ID"]
                      if plat["runner"] == "github-actions" else None)
        if plat["required"] and report["result"] != PASS:
            bad = [f"{c['id']} {c['result']}" for c in report["checks"] if c["result"] != PASS]
            refused.append(f"{rel}: required platform {pid} is {report['result']} ("
                           + ", ".join(bad) + ")")
    reviewed = None
    if len(set(commits.values())) > 1:
        refused.append("the qualification reports name different commits: "
                       + ", ".join(f"{p} {c[:12]}" for p, c in sorted(commits.items())))
    elif commits:
        reviewed = next(iter(commits.values()))

    # The maintainer record.
    record_rel = f"{rel_dir}/{RECORD_NAME}"
    template = render_template(man)
    state, record = committed_text(root, record_rel, refused, "maintainer record")
    if state == ABSENT:
        missing.append(f"no committed maintainer record {record_rel}"
                       + (" (a working-tree file exists but is not committed)"
                          if (root / record_rel).exists() else "")
                       + "; only the maintainer writes it")
    if record is not None:
        others = {}
        for path, _mode in (git_dir_files(root, "HEAD", RELEASES_REL) or {}).items():
            parts = path[len(RELEASES_REL) + 1:].split("/")
            if len(parts) == 2 and parts[1] == RECORD_NAME and parts[0] != version:
                raw = git_show(root, "HEAD", path)
                if raw is not None:
                    others[parts[0]] = raw.decode("utf-8", "replace")
        rprob, rec_sha = record_problems(record, man, template, others, cited)
        refused += [f"maintainer record: {p}" for p in rprob]
        if rec_sha is not None:
            if reviewed is not None and rec_sha != reviewed:
                refused.append(f"maintainer record: 'Reviewed commit:' {rec_sha[:12]} is not "
                               f"the commit the qualification reports name ({reviewed[:12]})")
            elif reviewed is None and not commits:
                reviewed = rec_sha

    # Revision binding.
    if reviewed is not None:
        mrel = f"{rel_dir}/{MANIFEST_NAME}"
        if not commit_exists(root, reviewed):
            refused.append(f"the reviewed commit {reviewed[:12]} is not in this repository")
        elif not is_ancestor(root, reviewed, "HEAD"):
            refused.append(f"the reviewed commit {reviewed[:12]} is not an ancestor of HEAD")
        else:
            changed = git(root, "diff", "--no-renames", "--name-only", reviewed, "HEAD")
            if changed is None:
                refused.append("cannot list the changes since the reviewed commit")
            else:
                allowed = {f"{rel_dir}/{f}" for f in ACCEPT_DELTA_FILES}
                outside = sorted(p for p in changed.splitlines() if p and p not in allowed
                                 and not p.startswith(f"{qdir}/"))
                if outside:
                    refused.append(f"paths outside the acceptance allowlist changed since the "
                                   f"reviewed commit {reviewed[:12]}: " + ", ".join(outside[:8])
                                   + (" ..." if len(outside) > 8 else ""))
                if mrel in changed.splitlines() or git_show(root, reviewed, mrel) is None:
                    refused.append(f"the manifest at HEAD is not the manifest of the reviewed "
                                   f"commit {reviewed[:12]}; a changed manifest needs a new "
                                   "qualification")

    # Required evidence, the generated template, artifacts.
    for ev in man["required_evidence"]:
        rel = f"{rel_dir}/{ev}"
        state, text = committed_text(root, rel, refused, "evidence")
        # Once a reviewed commit is established (a report exists), the evidence
        # it carries must be final. Before that a draft is expected.
        if state == OK and commits and ev.endswith(".md") and \
                is_draft(text.replace("\r\n", "\n")):
            refused.append(f"{rel} is marked as a draft; the reviewed commit must carry the "
                           "final file")
        if state == ABSENT:
            missing.append(f"required evidence {rel} is not committed")
    tpl_rel = f"{rel_dir}/{TEMPLATE_NAME}"
    _, tpl = committed_text(root, tpl_rel, refused, "template")
    if tpl is not None and tpl != template:
        refused.append(f"{tpl_rel} is not the generated template (run `python "
                       f"scripts/release_check.py template --version {version}`)")
    for name in (SUMS_NAME, PROVENANCE_NAME):
        rel = f"{rel_dir}/{name}"
        _, text = committed_text(root, rel, refused, "artifact file")
        if text is not None and text.strip() and not man["artifacts"]:
            refused.append(f"{rel} is not empty, but the manifest declares no artifacts")
    if not man["artifacts"]:
        notes.append("no artifacts are declared (packaging is Stage F); SHA256SUMS and "
                     "PROVENANCE.json are absent or empty and nothing is rebuilt")

    for n in notes:
        log(f"release-accept: note: {n}")
    for p in refused:
        log(f"release-accept: refused: {p}")
    for p in missing:
        log(f"release-accept: not yet: {p}")
    if refused:
        code, word = EXIT_INVALID, "REFUSED"
    elif missing:
        code, word = EXIT_NOT_YET, "NOT YET"
    else:
        code, word = EXIT_OK, "ACCEPTED"
    log(f"release-accept: {version}: {word}"
        + (f" (reviewed commit {reviewed[:12]})" if reviewed else "") + f"; exit {code}")
    return code


# --------------------------------------------------------------------------
# template

def run_template(root: Path, version: str, check_only: bool, log=print) -> int:
    rel_dir = version_dir(version)
    if not (root / rel_dir).is_dir():
        log(f"release-template: no release directory {rel_dir}")
        return EXIT_USAGE
    man, problems = _load_manifest(root, version, None)
    if man is None or problems:
        for p in problems:
            log(f"release-template: manifest: {p}")
        return EXIT_INVALID
    text = render_template(man)
    dest = root / rel_dir / TEMPLATE_NAME
    current = dest.read_text(encoding="utf-8") if dest.is_file() else None
    if check_only:
        ok = current == text
        log(f"release-template: {dest.relative_to(root).as_posix()} "
            f"{'is up to date' if ok else 'differs from the generated template'}")
        return EXIT_OK if ok else EXIT_INVALID
    dest.write_text(text, encoding="utf-8")
    log(f"release-template: wrote {dest.relative_to(root).as_posix()}")
    return EXIT_OK


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="mode", required=True)
    env_version = os.environ.get("RELEASE_VERSION")
    for name in ("check", "accept", "template"):
        p = sub.add_parser(name)
        p.add_argument("--version", default=env_version,
                       help="release candidate directory under docs/evidence/releases "
                            "(default: $RELEASE_VERSION)")
        if name == "check":
            p.add_argument("--platform", required=True)
            p.add_argument("--keep-going", action="store_true",
                           help="run the remaining checks after a FAIL")
            p.add_argument("--dry-run", action="store_true",
                           help="print the plan; run and write nothing (exit 3)")
        if name == "template":
            p.add_argument("--check", action="store_true", help="compare only")
    try:
        args = parser.parse_args(argv)
    except SystemExit as e:
        return EXIT_USAGE if e.code else EXIT_OK
    if not args.version or not VERSION_RE.fullmatch(args.version):
        print(f"release_check: --version (or RELEASE_VERSION) must name a version like "
              f"v0.1.0-rc.1, got {args.version!r}", file=sys.stderr)
        return EXIT_USAGE
    if args.mode == "check":
        if not ID_RE.fullmatch(args.platform):
            print(f"release_check: bad platform id {args.platform!r}", file=sys.stderr)
            return EXIT_USAGE
        return run_check(ROOT, args.version, args.platform, args.keep_going, args.dry_run)
    if args.mode == "accept":
        return run_accept(ROOT, args.version)
    return run_template(ROOT, args.version, args.check)


if __name__ == "__main__":
    raise SystemExit(main())
