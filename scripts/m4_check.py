#!/usr/bin/env python3
"""`make m4-check`: the M4 acceptance-term report (epic #163, Phase 7).

Reports the five M4 acceptance terms of docs/STATUS.md SEPARATELY, never
collapsed into one PASS:

  SCENARIO_PARITY       every declared M4 native-parity scenario target exits 0
                        (scoped: N scenarios, each under one fixed clock and seed)
  GAMEPLAY_RELIABILITY  every declared required gameplay branch is covered by a
                        check that ran and passed, no blocking inventory item
                        is open, and the branch list is maintainer-APPROVED
                        (docs/evidence/M4/gameplay-branches.json)
  PLAYABLE              a verified player session including fresh-process resume
  FULL_COMPLETION       both complete-game checks pass, including resume
  M4_ACCEPTED           PASS only if all four terms PASS and every M4 PLAN
                        requirement is met (R5: a committed maintainer record
                        with the required fields); otherwise NOT YET

Every check is declared in tests/scenarios/m4-manifest.json; nothing is
discovered implicitly at run time, and tests/test_m4_check.py fails when a
`test-m4-*` target or a scenario JSON file is missing from that manifest.

Statuses: PASS, FAIL, NOT RUN (not executed: skipped, prerequisite failed, or
no check exists), NOT YET (executed what exists, requirements unmet).

Exit policy: 0 when no term and no executed check is FAIL (NOT RUN and NOT YET
are allowed); 1 on any FAIL (including an incomplete manifest or a failed
`make sources`); with --require-accepted, 3 when M4_ACCEPTED is not PASS and
nothing FAILed. Ordinary PR CI runs without --require-accepted (regression
result); the final milestone gate is `make m4-accept` (--require-accepted
--per-prefix). The report is written to artifacts/m4-check/m4-check.json,
per-check logs to artifacts/m4-check/logs/. A PASS here is a technical result
of the commit it ran on; a local branch result is never mainline acceptance.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "artifacts/m4-check"
MANIFEST = ROOT / "tests/scenarios/m4-manifest.json"
BRANCHES = ROOT / "docs/evidence/M4/gameplay-branches.json"
MAKEFILE = ROOT / "Makefile"
SCENARIO_DIR = ROOT / "tests/scenarios"
MDLI = ROOT / ".cache/build/confusion_patched/mdli"

PASS, FAIL, NOT_RUN, NOT_YET = "PASS", "FAIL", "NOT RUN", "NOT YET"
UNCOVERED = "UNCOVERED"
TERMS = ("SCENARIO_PARITY", "GAMEPLAY_RELIABILITY", "PLAYABLE",
         "FULL_COMPLETION", "M4_ACCEPTED")
PER_PREFIX_TARGET = "m4-scenarios-per-prefix"
EXIT_OK, EXIT_FAIL, EXIT_NOT_ACCEPTED = 0, 1, 3


# --------------------------------------------------------------------------
# Manifest reading and completeness (pure; unit-tested)

def load_json(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def makefile_targets(text: str) -> set[str]:
    """Rule targets defined in a Makefile (`name:` at line start, not `:=`)."""
    return set(re.findall(r"^([A-Za-z0-9][A-Za-z0-9_.-]*)\s*:(?!=)", text, re.M))


def makefile_list_var(text: str, name: str) -> list[str]:
    """Words of a `NAME := a b \\ c` variable, continuation lines included."""
    m = re.search(rf"^{re.escape(name)}\s*:?=((?:.*\\\n)*.*)$", text, re.M)
    if not m:
        return []
    return m.group(1).replace("\\\n", " ").split()


def makefile_recipe(text: str, target: str) -> str:
    """The recipe lines (tab-indented) following `target:`."""
    m = re.search(rf"^{re.escape(target)}\s*:(?!=).*\n((?:\t.*\n?)*)", text, re.M)
    return m.group(1) if m else ""


def declared_targets(manifest: dict):
    for kind, key in (("scenario", "scenarios"), ("gameplay", "gameplay_regressions"),
                      ("persistence", "persistence"), ("playable", "playable_subchecks")):
        for entry in manifest.get(key, []):
            yield kind, key, entry.get("target")
    for kind, key, fields in (("playable-gate", "playable_gate", ("check",)),
                              ("completion", "full_completion", ("check", "resume_check"))):
        for field in fields:
            if target := manifest.get(key, {}).get(field):
                yield kind, key, target


def manifest_targets(manifest: dict) -> dict[str, str]:
    return {target: kind for kind, _, target in declared_targets(manifest) if target}


def completeness_problems(manifest: dict, makefile_text: str,
                          scenario_files: list[str], branches: dict) -> list[str]:
    """Every way the declared lists can drift from the repository.

    scenario_files are repository-relative paths of tests/scenarios/*.json.
    An empty list means the manifest is complete."""
    problems: list[str] = []
    targets = makefile_targets(makefile_text)
    scenarios = manifest.get("scenarios", [])
    if not scenarios:
        problems.append("manifest declares no scenarios")
    declared = manifest_targets(manifest)
    seen: set[str] = set()
    for kind, key, t in declared_targets(manifest):
        if not t:
            problems.append(f"{key} entry without a target")
            continue
        if t in seen:
            problems.append(f"target {t} declared twice")
        seen.add(t)
        if t not in targets:
            problems.append(f"{kind} target {t} is not a Makefile target")
    for t in sorted(targets):
        if t.startswith("test-m4-") and t not in declared:
            problems.append(f"Makefile target {t} is not in tests/scenarios/m4-manifest.json")
    for t, kind in declared.items():
        if t.startswith("test-m4-") and kind == "playable":
            problems.append(f"{t} must be a scenario or persistence entry, not {kind}")
    listed_files = {e.get("scenario_file") for e in scenarios}
    excluded = {e.get("file") for e in manifest.get("excluded_scenario_files", [])}
    for e in manifest.get("excluded_scenario_files", []):
        if not e.get("reason"):
            problems.append(f"excluded scenario file {e.get('file')} has no reason")
    for f in scenario_files:
        if f not in listed_files and f not in excluded:
            problems.append(f"scenario file {f} is neither an M4 scenario nor excluded "
                            "with a reason in tests/scenarios/m4-manifest.json")
    for f in sorted((listed_files | excluded) - set(scenario_files) - {None}):
        problems.append(f"manifest names {f}, which does not exist")
    per_prefix = makefile_list_var(makefile_text, "M4_SCENARIO_TESTS")
    runners = [e.get("runner_test") for e in scenarios]
    if sorted(per_prefix) != sorted(r for r in runners if r):
        problems.append("Makefile M4_SCENARIO_TESTS (m4-scenarios-per-prefix) differs from "
                        f"the manifest's runner_test list: {sorted(per_prefix)} vs "
                        f"{sorted(r for r in runners if r)}")
    for e in scenarios:
        rt = e.get("runner_test")
        if rt and rt not in makefile_recipe(makefile_text, e.get("target", "")):
            problems.append(f"target {e.get('target')} does not run its runner_test {rt}")
    for cat in branches.get("categories", []):
        for b in cat.get("branches", []):
            for c in b.get("checks", []):
                if c not in declared:
                    problems.append(f"branch {b.get('id')} cites {c}, which m4-check "
                                    "does not run (not in the manifest)")
    for item in branches.get("blocking_inventory", []):
        if item.get("status") not in ("open", "closed"):
            problems.append(f"blocking item {item.get('id')} has status "
                            f"{item.get('status')!r}; expected open or closed")
    if "baseline_version" in branches:
        history = branches.get("baseline_history") or []
        if not history or history[-1].get("version") != branches["baseline_version"]:
            problems.append("baseline_version does not match the last baseline_history "
                            "entry (every change to the required-branch list is versioned)")
    return problems


# --------------------------------------------------------------------------
# Term computation (pure; unit-tested). `results` maps a make target to a
# check record with at least {"status": PASS|FAIL|NOT RUN}.

def _status(results: dict, target: str) -> str:
    return results.get(target, {}).get("status", NOT_RUN)


def scenario_parity_term(manifest: dict, results: dict, problems: list[str],
                         per_prefix: dict | None = None) -> dict:
    names = [(e["name"], e["target"]) for e in manifest.get("scenarios", [])]
    per = {name: _status(results, t) for name, t in names}
    failed = [n for n, s in per.items() if s == FAIL]
    not_run = [n for n, s in per.items() if s != PASS and s != FAIL]
    reasons: list[str] = []
    if problems:
        reasons.append(f"manifest incomplete ({len(problems)} problem(s))")
    if failed:
        reasons.append("failed: " + ", ".join(failed))
    if per_prefix is not None and per_prefix.get("status") == FAIL:
        reasons.append(f"{PER_PREFIX_TARGET} failed")
    if problems or failed or (per_prefix is not None and per_prefix.get("status") == FAIL):
        status = FAIL
    elif not names or not_run:
        status = NOT_RUN
        reasons.append("not run: " + (", ".join(not_run) if not_run else "no scenarios"))
    else:
        status = PASS
    scope = (f"{len(names)} scenarios, each under one fixed clock and seed "
             f"(fixed_epoch {manifest.get('clock', {}).get('fixed_epoch')}, "
             f"{manifest.get('clock', {}).get('tz')}); per scenario, not gameplay coverage")
    if per_prefix is not None:
        scope += f"; per-prefix protocol: {per_prefix.get('status')}"
    return {"status": status, "scope": scope, "reasons": reasons, "scenarios": per,
            "per_prefix": None if per_prefix is None else per_prefix.get("status")}


def branch_status(branch: dict, results: dict) -> str:
    checks = branch.get("checks", [])
    if not checks:
        return UNCOVERED
    states = [_status(results, c) for c in checks]
    if FAIL in states:
        return FAIL
    if any(s != PASS for s in states):
        return NOT_RUN
    return PASS


def list_status_word(branches: dict) -> str:
    status = branches.get("list_status")
    return (status.split(" ")[0] if isinstance(status, str) else "") or "UNSPECIFIED"


def required_branch_ids(branches: dict) -> list[str]:
    return sorted(b["id"] for cat in branches.get("categories", [])
                  for b in cat.get("branches", []) if b.get("required", True))


def branch_set_digest(branches: dict) -> str:
    """SHA-256 over the required branches, one line per branch in id order:
    the id, a tab, and its covering checks sorted and comma-joined. Binding the
    checks means an approved branch cannot be re-pointed at a weaker check."""
    lines = sorted(f"{b['id']}\t{','.join(sorted(b.get('checks', [])))}"
                   for cat in branches.get("categories", [])
                   for b in cat.get("branches", []) if b.get("required", True))
    return hashlib.sha256("\n".join(lines).encode("utf-8")).hexdigest()


APPROVAL_TEXT_FIELDS = ("approved_by", "date", "decision")


def approval_problems(branches: dict) -> list[str]:
    """Why the required-branch list is not maintainer-approved (empty: approved).

    The approval is bound to one baseline (ADR-0063 amendment, 2026-11-29):
    `baseline_approval` must name the current `baseline_version` and the exact
    set of required branch ids with their covering checks. A later baseline, or any added, removed or
    renamed required branch, is unapproved until the maintainer's approval of
    that baseline is recorded. A PROVISIONAL or unspecified list is unapproved."""
    problems = []
    if list_status_word(branches) != "APPROVED":
        problems.append(f"list_status {list_status_word(branches)}")
    version = branches.get("baseline_version")
    if not isinstance(version, int) or isinstance(version, bool):
        problems.append("no integer baseline_version")
    approval = branches.get("baseline_approval")
    if not isinstance(approval, dict):
        problems.append("no baseline_approval record")
        return problems
    if approval.get("baseline_version") != version or isinstance(
            approval.get("baseline_version"), bool):
        problems.append(f"baseline_approval is for baseline v{approval.get('baseline_version')}, "
                        f"the list is baseline v{version}")
    ids = required_branch_ids(branches)
    if approval.get("required_branches") != len(ids):
        problems.append(f"baseline_approval covers {approval.get('required_branches')} "
                        f"required branches, the list has {len(ids)}")
    if approval.get("required_branches_sha256") != branch_set_digest(branches):
        problems.append("the required branch ids or their covering checks differ from the "
                        "approved set")
    for field in APPROVAL_TEXT_FIELDS:
        value = approval.get(field)
        if not isinstance(value, str) or not value.strip():
            problems.append(f"baseline_approval has no {field}")
    return problems


def list_approved(branches: dict) -> bool:
    return not approval_problems(branches)


def gameplay_reliability_term(branches: dict, results: dict) -> dict:
    per: dict[str, dict] = {}
    for cat in branches.get("categories", []):
        for b in cat.get("branches", []):
            if not b.get("required", True):
                continue
            per[b["id"]] = {"category": cat["name"], "status": branch_status(b, results),
                            "checks": b.get("checks", [])}
    open_items = [i["id"] for i in branches.get("blocking_inventory", [])
                  if i.get("status") != "closed"]
    by = lambda s: [k for k, v in per.items() if v["status"] == s]  # noqa: E731
    failed, uncovered, not_run = by(FAIL), by(UNCOVERED), by(NOT_RUN)
    reasons: list[str] = []
    if failed:
        reasons.append("covering check failed: " + ", ".join(failed))
    if uncovered:
        reasons.append(f"{len(uncovered)} of {len(per)} required branches have no "
                       "covering check: " + ", ".join(uncovered))
    if open_items:
        reasons.append("open blocking inventory items: " + ", ".join(open_items))
    if not_run:
        reasons.append("covering check not run: " + ", ".join(not_run))
    if not per:
        reasons.append("no required branches declared")
    unapproved = approval_problems(branches)
    approved = not unapproved
    if not approved:
        reasons.append("the required-branch list is not maintainer-approved "
                       f"({'; '.join(unapproved)})")
    if failed:
        status = FAIL
    elif uncovered or open_items or not per or not approved:
        status = NOT_YET
    elif not_run:
        status = NOT_RUN
    else:
        status = PASS
    covered = len(per) - len(uncovered)
    return {"status": status,
            "scope": f"{covered} of {len(per)} required branches have a covering check; "
                     f"branch list {'APPROVED' if approved else 'NOT APPROVED'}"
                     + (f" (baseline v{branches['baseline_version']})"
                        if approved and branches.get("baseline_version") else ""),
            "reasons": reasons, "branches": per, "blocking_open": open_items}


def playable_term(manifest: dict, results: dict) -> dict:
    subs = {e["name"]: _status(results, e["target"])
            for e in manifest.get("playable_subchecks", [])}
    failed = [n for n, s in subs.items() if s == FAIL]
    check = manifest.get("playable_gate", {}).get("check")
    if check:
        status = _status(results, check)
        reasons = [f"sub-check failed: {name}" for name in failed]
        if status != PASS:
            reasons.append(f"{check}: {status}")
        return {"status": FAIL if failed else status, "scope": f"player session check {check}",
                "reasons": reasons, "subchecks": subs}
    missing = list(manifest.get("playable_missing", [])) or ["no PLAYABLE gate declared"]
    reasons = ["sub-check failed: " + ", ".join(failed)] if failed else []
    reasons += [f"missing: {m}" for m in missing]
    # Passing sub-checks are evidence, never a PLAYABLE PASS: no gate exists.
    return {"status": FAIL if failed else NOT_RUN,
            "scope": "evidence sub-checks only; no verified PLAYABLE session gate",
            "reasons": reasons, "subchecks": subs}


def full_completion_term(manifest: dict, results: dict) -> dict:
    fc = manifest.get("full_completion", {})
    check = fc.get("check")
    if not check:
        return {"status": NOT_RUN, "scope": "no complete-game check exists",
                "reasons": [fc.get("reason", "no complete-game check declared")]}
    resume = fc.get("resume_check")
    if resume == check:
        return {"status": FAIL, "scope": "complete-game checks with fresh-process resume",
                "reasons": ["completion and resume require distinct checks"]}
    checks = {t: _status(results, t) for t in (check, resume) if t}
    reasons = [f"{t}: {s}" for t, s in checks.items() if s != PASS]
    if not resume:
        reasons.append("no complete-game resume check declared")
    status = FAIL if FAIL in checks.values() else NOT_RUN if reasons else PASS
    return {"status": status, "scope": "complete-game checks with fresh-process resume",
            "reasons": reasons, "checks": checks}


# The committed R5 maintainer record (ADR-0063 amendment, 2026-11-26). An agent
# may prepare a draft, but only the maintainer writes this record. The check
# verifies its form and its anchoring (tracked in git, reviewed commit an
# ancestor of the checked commit, source pins named), never its truth.
MAINTAINER_RECORD_SECTIONS = ("Accepted semantic deviations", "Evidence",
                              "Scope and consequences", "Remaining limitations")
_FIELD = r"^{name}:[ \t]*(?P<value>[^\n]*?)[ \t]*$"


def _visible_text(text: str) -> str:
    """The record as rendered: fenced code blocks and HTML comments removed,
    so a field written inside either never counts."""
    text = re.sub(r"<!--.*?-->", "", text, flags=re.S)
    return re.sub(r"^[ \t]*(```|~~~).*?^[ \t]*\1[^\n]*$", "", text, flags=re.S | re.M)


def _field_values(text: str, name: str) -> list[str]:
    return [m.group("value") for m in re.finditer(_FIELD.format(name=re.escape(name)),
                                                  text, re.M)]


def maintainer_record_problems(path: Path, lock_commits: list[str] | None = None,
                               check_git: bool = True) -> list[str]:
    if "draft" in path.name.lower():
        return ["a draft can never be the maintainer record"]
    if check_git:
        # The record is a Markdown document under docs/, never a symlink: the
        # revision binding exempts this path, so it must not be able to name
        # a code, test or data file.
        rel0 = path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else None
        if rel0 is None or not (rel0.startswith("docs/") and rel0.endswith(".md")):
            return ["the maintainer record must be a Markdown file under docs/"]
        if path.is_symlink():
            return ["the maintainer record may not be a symbolic link"]
    try:
        raw = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as e:
        return [f"unreadable ({getattr(e, 'strerror', None) or e})"]
    problems: list[str] = []
    if check_git:
        # The record that counts is the one committed at HEAD, not the file in
        # the working tree or the index.
        rel_record = path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else str(path)
        committed = git_raw("show", f"HEAD:{rel_record}")
        if committed is None:
            return ["not committed at HEAD, or git is unavailable"]
        if committed != raw:
            problems.append("the working-tree file differs from the record committed at HEAD")
        raw = committed
    text = _visible_text(raw)

    def one(name: str) -> str | None:
        values = _field_values(text, name)
        if len(values) != 1:
            problems.append(f"needs exactly one '{name}:' line (found {len(values)})")
            return None
        v = values[0]
        if not v or (v.startswith("(") and v.endswith(")")):
            problems.append(f"'{name}:' is empty or a placeholder")
            return None
        return v

    if (v := one("Maintainer acceptance")) is not None and v != "ACCEPTED":
        problems.append(f"'Maintainer acceptance:' is {v!r}, not ACCEPTED")
    one("Accepted by")
    if (v := one("Date")) is not None:
        try:
            datetime.strptime(v, "%Y-%m-%d")
        except ValueError:
            problems.append(f"'Date:' {v!r} is not a valid YYYY-MM-DD date")
    sha = one("Reviewed commit")
    if sha is not None and not re.fullmatch(r"[0-9a-f]{40}", sha):
        problems.append("'Reviewed commit:' is not a 40-hex commit SHA")
        sha = None
    pins = one("Source pins")
    if pins is not None:
        missing = [c for c in (lock_commits or []) if c[:7] not in pins]
        if missing:
            problems.append("'Source pins:' does not name the sources.lock.json commits "
                            + ", ".join(c[:7] for c in missing))
    # Each required section exists and has a non-empty body.
    for sec in MAINTAINER_RECORD_SECTIONS:
        m = re.search(rf"^##[ \t]+{re.escape(sec)}[ \t]*\n(?P<body>.*?)(?=^##[ \t]|\Z)",
                      text, re.M | re.S)
        if not m:
            problems.append(f"missing section '## {sec}'")
        elif not m.group("body").strip():
            problems.append(f"section '## {sec}' is empty")
    if check_git:
        rel_path = path.relative_to(ROOT).as_posix() if path.is_relative_to(ROOT) else str(path)
        if git("ls-files", "--error-unmatch", "--", rel_path) is None:
            problems.append("not a committed (git-tracked) file, or git is unavailable")
        if sha is not None and git("merge-base", "--is-ancestor", sha, "HEAD") is None:
            problems.append(f"reviewed commit {sha[:12]} is not an ancestor of the checked "
                            "commit, or git is unavailable")
        elif sha is not None:
            problems += revision_binding_problems(sha, rel_path)
        # The record that counts is the committed one: an uncommitted edit of
        # a tracked file (PENDING changed to ACCEPTED locally) must not pass.
        dirty = git("status", "--porcelain", "--untracked-files=no")
        if dirty is None:
            problems.append("git status is unavailable; a clean tracked tree cannot be shown")
        elif dirty:
            problems.append("the tracked working tree has uncommitted changes; acceptance "
                            "is computed for a committed revision only")
        # assume-unchanged ("h"/lower case) and skip-worktree ("S") entries hide
        # edits from git status.
        flags = git("ls-files", "-v")
        if flags is None:
            problems.append("git ls-files is unavailable; hidden index flags cannot be ruled out")
        else:
            hidden = [ln[2:] for ln in flags.splitlines() if ln[:1] == "S" or ln[:1].islower()]
            if hidden:
                problems.append("tracked files are marked assume-unchanged or skip-worktree: "
                                + ", ".join(hidden[:8]))
    return problems


# What may differ between the commit the maintainer reviewed and the commit
# being accepted (ADR-0063 amendment, 2026-11-29): the record itself, the
# manifest line that cites it, and documentation. Anything else (runtime,
# game adapter, tests, fixtures, scripts, Makefile, workflows, evidence data)
# means the accepted revision is not the reviewed one.
def acceptance_delta_allowed(path: str, record_path: str) -> bool:
    if path in (record_path, MANIFEST.relative_to(ROOT).as_posix(), "README.md"):
        return True
    return path.startswith("docs/") and path.endswith(".md")


def _without_record_pointer(manifest: dict) -> dict:
    """The manifest with every R5 `maintainer_record` value blanked."""
    out = json.loads(json.dumps(manifest))
    for req in out.get("m4_plan_requirements", []):
        if str(req.get("id", "")).startswith("R5"):
            req["maintainer_record"] = None
    return out


def manifest_delta_problems(sha: str) -> list[str]:
    """Since the reviewed commit the manifest may change in one place only:
    the R5 requirement's `maintainer_record` pointer."""
    rel_manifest = MANIFEST.relative_to(ROOT).as_posix()
    try:
        before = json.loads(git_raw("show", f"{sha}:{rel_manifest}") or "")
        after = json.loads(git_raw("show", f"HEAD:{rel_manifest}") or "")
    except ValueError:
        return ["the manifest cannot be read at the reviewed commit and at HEAD"]
    if _without_record_pointer(before) != _without_record_pointer(after):
        return ["the manifest changed since the reviewed commit in more than the R5 "
                "maintainer_record pointer"]
    return []


def revision_binding_problems(sha: str, record_path: str) -> list[str]:
    # --no-renames: a file moved to docs/x.md must show as a deletion of the
    # original path, not only as the new Markdown file.
    changed = git("diff", "--no-renames", "--name-only", sha, "HEAD")
    if changed is None:
        return ["cannot list the changes since the reviewed commit (git unavailable)"]
    outside = sorted(p for p in changed.splitlines()
                     if p and not acceptance_delta_allowed(p, record_path))
    if outside:
        shown = ", ".join(outside[:8]) + (" ..." if len(outside) > 8 else "")
        return [f"files other than the record, the manifest and documentation changed "
                f"since the reviewed commit {sha[:12]}: {shown}"]
    if MANIFEST.relative_to(ROOT).as_posix() in changed.splitlines():
        return manifest_delta_problems(sha)
    return []


def m4_accepted_term(terms: dict, manifest: dict, results: dict,
                     per_prefix: dict | None) -> dict:
    """M4_ACCEPTED (ADR-0063 and its 2026-11-26 amendment): all four terms PASS,
    every PLAN requirement met, and the run was the full final gate: the
    per-prefix protocol ran and passed and no declared check was left NOT RUN."""
    unmet: list[str] = []
    reqs = manifest.get("m4_plan_requirements", [])
    cited = {r.get("satisfied_by_term") for r in reqs}
    for name in TERMS[:-1]:   # all four terms are required, cited by a requirement or not
        if name not in cited and terms.get(name, {}).get("status") != PASS:
            unmet.append(f"{name} is {terms.get(name, {}).get('status', NOT_RUN)}")
    lock = []
    try:
        lock = [v["commit"] for v in load_json(ROOT / "sources.lock.json")["sources"].values()]
    except (OSError, KeyError, ValueError):
        unmet.append("sources.lock.json unreadable")
    # R5 cannot be dropped, renamed or re-pointed at a term by editing the
    # manifest: exactly one maintainer-record requirement must be declared.
    r5 = [r for r in reqs if str(r.get("id", "")).startswith("R5")]
    if len(r5) != 1 or r5[0].get("maintainer_record_policy") is None:
        unmet.append("the manifest must declare exactly one R5 maintainer-record "
                     f"requirement with its policy (found {len(r5)})")
    if os.environ.get("MAKE"):
        unmet.append("MAKE is overridden in the environment; acceptance uses the plain make")
    for req in reqs:
        term = req.get("satisfied_by_term")
        if req.get("maintainer_record_policy") is not None or str(req.get("id", "")).startswith("R5"):
            # R5 is satisfied only by the maintainer's record, never by a term.
            if term:
                unmet.append(f"{req['id']}: may not be satisfied by a term ({term}); "
                             "only the maintainer record counts")
            elif not req.get("maintainer_record"):
                unmet.append(f"{req['id']}: {req['text']} (no maintainer record)")
            elif not (ROOT / req["maintainer_record"]).is_file():
                unmet.append(f"{req['id']}: maintainer record {req['maintainer_record']} missing")
            else:
                unmet += [f"{req['id']}: maintainer record {req['maintainer_record']}: {p}"
                          for p in maintainer_record_problems(ROOT / req["maintainer_record"], lock)]
        elif term:
            if terms.get(term, {}).get("status") != PASS:
                unmet.append(f"{req['id']}: {term} is "
                             f"{terms.get(term, {}).get('status', NOT_RUN)} ({req['text']})")
        else:
            unmet.append(f"{req['id']}: declares neither a term nor a maintainer record")
    if not reqs:
        unmet.append("no M4 PLAN requirements declared")
    if per_prefix is None or per_prefix.get("status") != PASS:
        unmet.append("the per-prefix protocol did not run and pass (the final gate is "
                     "`make m4-accept`)")
    skipped = sorted(n for n, e in results.items() if e.get("status") == NOT_RUN)
    if skipped:
        unmet.append("declared checks not run: " + ", ".join(skipped))
    return {"status": NOT_YET if unmet else PASS,
            "scope": "technical result of this run; mainline acceptance is recorded by "
                     "the maintainer in docs/STATUS.md",
            "reasons": unmet}


def compute_terms(manifest: dict, branches: dict, results: dict, problems: list[str],
                  per_prefix: dict | None = None) -> dict:
    terms = {
        "SCENARIO_PARITY": scenario_parity_term(manifest, results, problems, per_prefix),
        "GAMEPLAY_RELIABILITY": gameplay_reliability_term(branches, results),
        "PLAYABLE": playable_term(manifest, results),
        "FULL_COMPLETION": full_completion_term(manifest, results),
    }
    terms["M4_ACCEPTED"] = m4_accepted_term(terms, manifest, results, per_prefix)
    return terms


def exit_code(terms: dict, checks: list[dict], problems: list[str],
              require_accepted: bool = False) -> int:
    if problems or any(c.get("status") == FAIL for c in checks) or \
            any(t["status"] == FAIL for t in terms.values()):
        return EXIT_FAIL
    if require_accepted and terms["M4_ACCEPTED"]["status"] != PASS:
        return EXIT_NOT_ACCEPTED
    return EXIT_OK


# --------------------------------------------------------------------------
# Execution and provenance

def rel(path: Path) -> str:
    try:
        return Path(os.path.abspath(path)).relative_to(ROOT).as_posix()
    except ValueError:
        return str(path)


def sha256_file(path: Path) -> str | None:
    if not path.is_file():
        return None
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def git_raw(*args: str) -> str | None:
    """git's stdout exactly as written (no stripping), or None on failure."""
    r = subprocess.run(["git", "-c", f"safe.directory={ROOT}", *args], cwd=ROOT,
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    return r.stdout if r.returncode == 0 else None


def git(*args: str) -> str | None:
    # safe.directory: CI containers check the repository out as another user,
    # and git then refuses to read it ("dubious ownership"), which left the
    # report without a commit. Trusting exactly this checkout for this one
    # read-only call changes nothing else.
    r = subprocess.run(["git", "-c", f"safe.directory={ROOT}", *args], cwd=ROOT,
                       capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None


def git_commit() -> tuple[str | None, str]:
    """The checked-out commit and where it came from. GITHUB_SHA (on a
    pull_request event, GitHub's merge commit) only when git cannot answer."""
    sha = git("rev-parse", "HEAD")
    if sha:
        return sha, "git rev-parse HEAD"
    env = os.environ.get("GITHUB_SHA")
    if env:
        return env, "GITHUB_SHA (git unavailable)"
    return None, "unavailable"


def tool_version(cmd: list[str]) -> str | None:
    try:
        r = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return (r.stdout or r.stderr).strip() if r.returncode == 0 else None


# Inherited make flags can turn a failing recipe into exit 0 (`-i`, `-k`, `-n`,
# `-t`, `-q`). Every target runs without them, whatever the caller's make had.
SCRUBBED_ENV = ("MAKEFLAGS", "MFLAGS", "GNUMAKEFLAGS", "MAKEOVERRIDES", "MAKELEVEL",
                "MAKEFILES")


def child_env() -> dict[str, str]:
    return {k: v for k, v in os.environ.items() if k not in SCRUBBED_ENV}


def run_target(name: str, command: list[str], timeout: float, logs: Path) -> dict:
    logs.mkdir(parents=True, exist_ok=True)
    log = logs / f"{name}.log"
    start = time.monotonic()
    with log.open("w", encoding="utf-8") as fh:
        fh.write(f"$ {' '.join(command)}\n")
        fh.flush()
        try:
            r = subprocess.run(command, cwd=ROOT, stdout=fh, stderr=subprocess.STDOUT,
                               timeout=timeout, env=child_env())
            code: int | None = r.returncode
        except subprocess.TimeoutExpired:
            fh.write(f"\nTIMEOUT after {timeout} s\n")
            code = None
        fh.write(f"[exit {code}]\n")
    return {"name": name, "command": " ".join(command), "exit_code": code,
            "status": PASS if code == 0 else FAIL,
            "duration_s": round(time.monotonic() - start, 1), "log": rel(log)}


def log_tail(path: str, lines: int = 40) -> str:
    try:
        text = (ROOT / path).read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return ""
    return "\n".join(text[-lines:])


def print_table(terms: dict) -> None:
    print("\nm4-check: acceptance terms (separate; never collapsed)")
    print(f"  {'TERM':22} {'STATUS':8}  SCOPE / REASONS")
    for name in TERMS:
        t = terms[name]
        print(f"  {name:22} {t['status']:8}  {t['scope']}")
        for r in t["reasons"]:
            print(f"  {'':22} {'':8}  - {r}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--scenarios-only", action="store_true",
                        help="run only `make sources` and the scenario targets; the "
                             "persistence and PLAYABLE sub-checks are reported NOT RUN")
    parser.add_argument("--per-prefix", action="store_true",
                        help=f"also run `make {PER_PREFIX_TARGET}` (slow; not default)")
    parser.add_argument("--skip", action="append", default=[], metavar="TARGET",
                        help="do not run this declared target (reported NOT RUN); repeatable")
    parser.add_argument("--require-accepted", action="store_true",
                        help=f"exit {EXIT_NOT_ACCEPTED} unless M4_ACCEPTED is PASS")
    parser.add_argument("--report", type=Path, default=OUT / "m4-check.json")
    parser.add_argument("--target-timeout", type=float,
                        default=float(os.environ.get("M4_TARGET_TIMEOUT", "1800")))
    args = parser.parse_args(argv)

    manifest, branches = load_json(MANIFEST), load_json(BRANCHES)
    declared = manifest_targets(manifest)
    unknown = [s for s in args.skip if s not in declared]
    if unknown:
        parser.error(f"--skip names undeclared target(s): {unknown}")
    makefile_text = MAKEFILE.read_text(encoding="utf-8")
    scenario_files = sorted(rel(p) for p in SCENARIO_DIR.glob("*.json"))
    problems = completeness_problems(manifest, makefile_text, scenario_files, branches)
    print(f"m4-check: manifest completeness "
          f"{'PASS' if not problems else 'FAIL'} ({rel(MANIFEST)}, {rel(BRANCHES)})", flush=True)
    for p in problems:
        print(f"m4-check:   - {p}", flush=True)

    py = sys.executable
    make = [os.environ.get("MAKE", "make"), "--no-print-directory", f"PYTHON={py}"]
    logs = args.report.parent / "logs"
    checks: list[dict] = []
    results: dict[str, dict] = {}

    def run(name: str, kind: str, why_not: str | None) -> dict:
        if why_not:
            entry = {"name": name, "command": " ".join(make + [name]), "exit_code": None,
                     "status": NOT_RUN, "reason": why_not}
        else:
            entry = run_target(name, make + [name], args.target_timeout, logs)
        entry["kind"] = kind
        checks.append(entry)
        results[name] = entry
        extra = entry.get("reason") or f"{entry['duration_s']}s {entry['log']}"
        print(f"m4-check: {kind:11} {name:30} {entry['status']:8} "
              f"exit={entry['exit_code']} {extra}", flush=True)
        if entry["status"] == FAIL:
            print(f"m4-check: last lines of {entry['log']}:\n{log_tail(entry['log'])}",
                  flush=True)
        return entry

    src = run("sources", "prerequisite", None)
    blocked = None if src["status"] == PASS else "make sources failed"
    for e in manifest["scenarios"]:
        run(e["target"], "scenario",
            blocked or ("skipped by --skip" if e["target"] in args.skip else None))
    per_prefix = None
    if args.per_prefix:
        per_prefix = run(PER_PREFIX_TARGET, "per-prefix", blocked)
    for name, kind in declared.items():
        if kind == "scenario":
            continue
        why = blocked or ("not run: --scenarios-only" if args.scenarios_only else None) \
            or ("skipped by --skip" if name in args.skip else None)
        run(name, kind, why)

    terms = compute_terms(manifest, branches, results, problems, per_prefix)
    code = exit_code(terms, checks, problems, args.require_accepted)
    lock = load_json(ROOT / "sources.lock.json")
    dirty = git("status", "--porcelain", "--untracked-files=no")
    scen_counts = {}
    for e in manifest["scenarios"]:
        try:
            scen_counts[e["name"]] = len(load_json(ROOT / e["scenario_file"])["commands"])
        except (OSError, KeyError, ValueError):
            scen_counts[e["name"]] = None
    commit, commit_source = git_commit()
    report = {
        "schema_version": 1,
        "target": "make m4-accept" if (args.require_accepted and args.per_prefix)
                  else "make m4-check",
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "mode": {"scenarios_only": args.scenarios_only, "per_prefix": args.per_prefix,
                 "skip": args.skip, "require_accepted": args.require_accepted,
                 "target_timeout_s": args.target_timeout},
        "git_commit": commit,
        "git_commit_source": commit_source,
        "git_branch": git("rev-parse", "--abbrev-ref", "HEAD"),
        "git_worktree_dirty": bool(dirty) if dirty is not None else None,
        "make_command": make,
        "scrubbed_environment": {k: os.environ[k] for k in SCRUBBED_ENV if k in os.environ},
        "sources_lock": {k: v["commit"] for k, v in lock["sources"].items()},
        "racket_version": tool_version([os.environ.get("RACKET", "racket"), "--version"]),
        "python": sys.version.split()[0],
        "mdli_sha256": sha256_file(MDLI),
        "mdli_note": "the scenario targets compare with committed native captures and "
                     "do not run mdli; recorded for provenance only",
        "manifests": {rel(MANIFEST): sha256_file(MANIFEST), rel(BRANCHES): sha256_file(BRANCHES)},
        "clock": manifest.get("clock"),
        "scenario_command_counts": scen_counts,
        "manifest_completeness": {"status": FAIL if problems else PASS, "problems": problems},
        "checks": checks,
        "terms": terms,
        "exit_policy": f"{EXIT_OK}: no FAIL (NOT RUN / NOT YET allowed); {EXIT_FAIL}: any "
                       f"FAIL; {EXIT_NOT_ACCEPTED}: --require-accepted and M4_ACCEPTED "
                       "not PASS",
        "exit_code": code,
        "regression_result": "FAIL" if code == EXIT_FAIL else "OK",
        "milestone_acceptance": terms["M4_ACCEPTED"]["status"],
        "result_meaning": "regression_result OK means every executed check passed (the "
                          "ordinary PR gate); it is not milestone acceptance. Milestone "
                          "acceptance is M4_ACCEPTED PASS under `make m4-accept` "
                          "(--require-accepted), plus the maintainer's committed record.",
        "claim": "technical result of this commit only; a local branch result is not "
                 "mainline acceptance, and no term is decided here beyond what ran",
    }
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print_table(terms)
    print(f"\nm4-check: regression result "
          f"{'FAIL' if code == EXIT_FAIL else 'OK (no executed check failed)'}; "
          f"milestone acceptance M4_ACCEPTED {terms['M4_ACCEPTED']['status']}"
          f"{'' if args.require_accepted else ' (not required in this mode)'}")
    print(f"m4-check: exit {code}; report {rel(args.report)}; commit "
          f"{(report['git_commit'] or '?')[:7]}{' (dirty)' if report['git_worktree_dirty'] else ''}")
    return code


if __name__ == "__main__":
    raise SystemExit(main())
