"""Release qualification and acceptance (scripts/release_check.py, ADR-0066).

Offline. Every repository is a temporary git repository built here: an M4
baseline (a commit whose R5 record names an earlier reviewed commit, tagged
m4-accepted), a reviewed commit holding the release manifest, and an
acceptance commit adding qualification reports and the maintainer record.
`check` runs real `make` against a fake Makefile whose m4-check and m4-accept
recipes write m4_check-shaped JSON reports; the toolchain is faked. No Racket,
no game run.
"""
from __future__ import annotations

import hashlib
import json
import re
import os
import subprocess as sp
import sys
from copy import deepcopy
from pathlib import Path

import pytest

from scripts import m4_check as m4
from scripts import release_check as rc
from scripts.release_check import FAIL, NOT_RUN, NOT_YET, PASS

V = "v9.9.9-rc.1"
VDIR = rc.version_dir(V)
GAME_COMMIT = "b" * 40
GAME = [(f"f{i:02}.mud", f"{i:064x}") for i in range(13)]
LOCK = {"schema_version": 1, "sources": {
    "mit_zork": {"url": "u", "commit": "a" * 40},
    "mdlzork": {"url": "u", "commit": GAME_COMMIT}}}
R5_ID = "R5-accepted-exceptions-justified"
R5_RECORD = "docs/evidence/M4/R5-MAINTAINER-RECORD.md"
TC = {"racket": "/usr/bin/racket", "racket_version": "8.10", "racket_vm": "bc",
      "racket_banner": "Welcome to Racket v8.10 [bc].", "python": "3.9.2",
      "python_executable": sys.executable, "git": "git version 2.30.2", "os": "linux",
      "arch": "x86_64", "github_actions": False, "ci": {}}

FAKE_M4 = r'''
import json, os, subprocess, sys
mode, args = sys.argv[1], sys.argv[2:]
report = [args[i + 1] for i, a in enumerate(args) if a == "--report"][-1]
tt = [float(args[i + 1]) for i, a in enumerate(args) if a == "--target-timeout"]
target_timeout = tt[-1] if tt else 1800.0
head = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True,
                      text=True).stdout.strip()
scen = os.environ.get("FAKE_M4", "good")
reviewed = os.environ["FAKE_M4_REVIEWED"]
accept = mode == "accept"
checks = [{"name": "sources", "status": "PASS"}, {"name": "test-m4-a", "status": "PASS"}]
if accept:
    checks.append({"name": "m4-scenarios-per-prefix", "status": "PASS"})
terms = {t: {"status": "PASS", "reasons": []} for t in
         ("SCENARIO_PARITY", "GAMEPLAY_RELIABILITY", "PLAYABLE", "FULL_COMPLETION")}
reason = ("R5-accepted-exceptions-justified: maintainer record "
          "docs/evidence/M4/R5-MAINTAINER-RECORD.md: files other than the record, the "
          "manifest and documentation changed since the reviewed commit "
          + reviewed[:12] + ": code.rkt")
terms["M4_ACCEPTED"] = {"status": "NOT YET", "reasons": [reason]}
code = 3 if accept else 0
if scen == "extra-reason" and accept:
    terms["M4_ACCEPTED"]["reasons"].append("MAKE is overridden in the environment")
if scen == "accepted" and accept:
    terms["M4_ACCEPTED"] = {"status": "PASS", "reasons": []}
    code = 0
if scen == "term-not-run" and not accept:
    terms["PLAYABLE"]["status"] = "NOT RUN"
if scen == "no-report":
    sys.exit(code)
rep = {"schema_version": 1, "target": "make m4-accept" if accept else "make m4-check",
       "mode": {"scenarios_only": False, "per_prefix": accept, "skip": [],
                "require_accepted": accept, "target_timeout_s": target_timeout},
       "git_commit": head, "git_worktree_dirty": False,
       "manifest_completeness": {"status": "PASS", "problems": []},
       "checks": checks, "terms": terms, "exit_code": code, "regression_result": "OK",
       "milestone_acceptance": terms["M4_ACCEPTED"]["status"]}
os.makedirs(os.path.dirname(report), exist_ok=True)
with open(report, "w") as fh:
    json.dump(rep, fh)
if scen == "crash-after-report" and accept:
    sys.exit(2)
sys.exit(code)
'''

MAKEFILE = """\
m4-check:
\t@$(PYTHON) fake_m4.py check $(M4_CHECK_ARGS)
m4-accept:
\t@$(PYTHON) fake_m4.py accept --report artifacts/m4-accept/m4-check.json $(M4_CHECK_ARGS)
"""


def game_manifest_rkt(files=GAME, commit=GAME_COMMIT) -> str:
    rows = "\n".join(f'    ("{n}" "{h}")' for n, h in files)
    return (f'#lang racket/base\n(define pinned-game-commit "{commit}")\n'
            f"(define pinned-game-files\n  '(\n{rows}))\n")


PY_OK = [sys.executable, "-c", "pass"]


def manifest(baseline: str, record_reviewed: str, **over) -> dict:
    def cmd(cid, cat, argv=PY_OK):
        return {"id": cid, "category": cat, "description": cid, "status": "active",
                "kind": "command", "timeout_s": 60, "argv": list(argv)}
    checks = [cmd("smoke", "regression"), cmd("inst", "installation"), cmd("use", "usability"),
              cmd("pers", "persistence"), cmd("pack", "packaging"), cmd("lic", "licensing"),
              {"id": "m4c", "category": "m4", "description": "m4", "status": "active",
               "kind": "m4-check", "timeout_s": 60, "make": "m4-check",
               "m4_target_timeout_s": 2400},
              {"id": "m4a", "category": "m4", "description": "m4", "status": "active",
               "kind": "m4-accept", "timeout_s": 60, "make": "m4-accept",
               "m4_target_timeout_s": 7200}]
    ids = [c["id"] for c in checks]
    plat = {"os": "linux", "arch": "x86_64", "racket_version": "8.10", "racket_vm": "bc",
            "runner": "local", "checks": ids}
    man = {
        "schema_version": 1, "version": V, "note": "test",
        "m4_baseline": {"tag": "m4-accepted", "commit": baseline, "record": R5_RECORD,
                        "record_reviewed_commit": record_reviewed,
                        "manifest": "tests/scenarios/m4-manifest.json"},
        "sources": {"lock_file": "sources.lock.json",
                    "pins": {k: v["commit"] for k, v in LOCK["sources"].items()},
                    "game_files": {"commit": GAME_COMMIT, "directory": "game",
                                   "manifest_source": "zork/pinned-game-manifest.rkt",
                                   "files": [{"name": n, "sha256": h} for n, h in GAME]}},
        "platforms": [dict(id="p-req", required=True, **deepcopy(plat)),
                      dict(id="p-opt", required=False, **deepcopy(plat))],
        "checks": checks,
        "required_evidence": ["LIMITATIONS.md", "MAINTAINER-RECORD-TEMPLATE.md"],
        "permitted_deviations": [{"id": "m4", "description": "d", "reference": R5_RECORD}],
        "maintainer_acceptance": {"record": "MAINTAINER-RECORD.md",
                                  "template": "MAINTAINER-RECORD-TEMPLATE.md",
                                  "required_fields": list(rc.RECORD_FIELDS),
                                  "required_sections": list(rc.RECORD_SECTIONS),
                                  "decision": "ACCEPTED", "policy": "p"},
        "artifacts": [],
    }
    man.update(over)
    return man


def record(reviewed: str, version: str = V, results=None, **fields) -> str:
    f = {"Version": version, "Reviewed commit": reviewed, "Decision": "ACCEPTED",
         "Accepted by": "A. Maintainer", "Date": "2026-12-01",
         "Limitations acknowledged": "yes"}
    f.update(fields)
    head = "".join(f"{k}: {v}\n" for k, v in f.items() if v is not None)
    results = {"p-req": PASS, "p-opt": PASS} if results is None else results
    rows = "".join(f"- {p}: {r} (qualification/{p}.json)\n" for p, r in results.items())
    return (f"# Maintainer record: {version}\n\n{head}\n## Platform results\n\n{rows}\n"
            "## Notes\n\nNone.\n")


class Repo:
    def __init__(self, root: Path):
        self.root = root

    def g(self, *a) -> str:
        r = sp.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid",
                    "-c", "commit.gpgsign=false", *a], cwd=self.root, check=True,
                   capture_output=True, text=True)
        return r.stdout.strip()

    def write(self, rel: str, text: str) -> Path:
        p = self.root / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
        return p

    def commit(self, msg: str = "c") -> str:
        self.g("add", "-A")
        self.g("commit", "-q", "--allow-empty", "-m", msg)
        return self.g("rev-parse", "HEAD")

    @property
    def man(self) -> dict:
        return json.loads((self.root / VDIR / rc.MANIFEST_NAME).read_text())

    def set_manifest(self, man: dict) -> None:
        self.write(f"{VDIR}/{rc.MANIFEST_NAME}", json.dumps(man, indent=2) + "\n")
        self.write(f"{VDIR}/{rc.TEMPLATE_NAME}", rc.render_template(man))

    def report(self, pid: str, commit: str | None = None, results=None, tc=None,
               **over) -> dict:
        commit = commit or self.reviewed
        tc = dict(TC) if tc is None else tc
        man = json.loads(self.g("show", f"{commit}:{VDIR}/{rc.MANIFEST_NAME}"))
        plat = rc.platform_by_id(man, pid)
        decl = rc.checks_by_id(man)
        checks = []
        for cid in plat["checks"]:
            d = decl[cid]
            res = (results or {}).get(cid, PASS if d["status"] == "active" else NOT_RUN)
            out_rel = rc.out_dir_rel(V, pid)
            active = d["status"] == "active"
            m4rep = ({"path": rc.m4_report_rel(out_rel, cid), "sha256": "0" * 64}
                     if active and d["kind"] != "command" and res == PASS else None)
            checks.append({"id": cid, "category": d["category"], "kind": d.get("kind"),
                           "command": (rc.planned_command(d, tc["python_executable"],
                                                          tc["racket"], out_rel)
                                       if active else None),
                           "timeout_s": d.get("timeout_s"),
                           "expected": "x",
                           "exit_code": ((2 if d.get("kind") == "m4-accept" else 0)
                                         if res == PASS else None),
                           "result": res, "reason": None, "log": None, "duration_s": 1.0,
                           "m4_report": m4rep})
        raw = sp.run(["git", "show", f"{commit}:{VDIR}/{rc.MANIFEST_NAME}"], cwd=self.root,
                     capture_output=True, check=True).stdout
        rep = {"schema_version": 1, "kind": "release-qualification", "version": V,
               "platform": plat, "required": plat["required"],
               "generated_at": "2026-11-30T00:00:00+00:00", "commit": commit,
               "tree": self.g("rev-parse", f"{commit}^{{tree}}"),
               "manifest": {"path": f"{VDIR}/{rc.MANIFEST_NAME}",
                            "sha256": hashlib.sha256(raw).hexdigest()},
               "toolchain": tc, "checks": checks, "artifacts": {},
               "result": rc.overall([c["result"] for c in checks]),
               "exit_policy": "x", "claim": "x"}
        rep.update(over)
        self.write(f"{VDIR}/qualification/{pid}.json", json.dumps(rep, indent=2) + "\n")
        return rep

    def accept(self) -> tuple[int, str]:
        lines: list[str] = []
        code = rc.run_accept(self.root, V, log=lines.append)
        return code, "\n".join(lines)

    def check(self, pid: str = "p-req", **kw) -> tuple[int, str]:
        lines: list[str] = []
        code = rc.run_check(self.root, V, pid, log=lines.append, **kw)
        return code, "\n".join(lines)


@pytest.fixture
def repo(tmp_path, monkeypatch):
    """A repository at the reviewed commit: M4 baseline, a later code change,
    and the release directory (manifest, LIMITATIONS.md, template)."""
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setenv("GIT_CONFIG_NOSYSTEM", "1")
    for k in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_CONFIG_PARAMETERS", "MAKE",
              "M4_CHECK_ARGS", "GITHUB_ACTIONS", "RACKET"):
        monkeypatch.delenv(k, raising=False)
    monkeypatch.setattr(rc, "detect_toolchain", lambda: dict(TC))
    root = tmp_path / "repo"
    root.mkdir()
    r = Repo(root)
    r.g("init", "-q")
    r.write("code.rkt", "1\n")
    r.write("sources.lock.json", json.dumps(LOCK))
    r.write("zork/pinned-game-manifest.rkt", game_manifest_rkt())
    r.write("tests/scenarios/m4-manifest.json", json.dumps({"m4_plan_requirements": [
        {"id": R5_ID, "text": "t", "maintainer_record": R5_RECORD,
         "maintainer_record_policy": "p"}]}))
    r.write("Makefile", MAKEFILE)
    r.write("fake_m4.py", FAKE_M4)
    r.write(".gitignore", "artifacts/\n")
    r.m4_reviewed = r.commit("code")
    r.write(R5_RECORD, f"Maintainer acceptance: ACCEPTED\nReviewed commit: {r.m4_reviewed}\n")
    r.baseline = r.commit("m4 record")
    r.g("tag", "m4-accepted")
    monkeypatch.setenv("FAKE_M4_REVIEWED", r.m4_reviewed)
    r.write("code.rkt", "2\n")
    r.set_manifest(manifest(r.baseline, r.m4_reviewed))
    r.write(f"{VDIR}/LIMITATIONS.md", "# Limitations\n")
    r.reviewed = r.commit("release candidate")
    return r


@pytest.fixture
def accepted(repo):
    """The positive path: both reports PASS for the reviewed commit and a
    valid record, committed on top."""
    repo.report("p-req")
    repo.report("p-opt")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed))
    repo.write(f"{VDIR}/{rc.TECH_REPORT_NAME}", "# Technical report\n")
    repo.commit("acceptance")
    return repo


# -- accept: positive path and NOT YET ---------------------------------------

def test_all_good_accepts(accepted):
    code, out = accepted.accept()
    assert code == rc.EXIT_OK, out
    assert "ACCEPTED" in out and "no artifacts are declared" in out


def test_report_of_optional_platform_is_not_required(repo):
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    assert repo.accept()[0] == rc.EXIT_OK


def test_optional_platform_may_fail_if_cited_as_failed(repo):
    repo.report("p-req")
    repo.report("p-opt", results={"smoke": FAIL})
    repo.write(f"{VDIR}/{rc.RECORD_NAME}",
               record(repo.reviewed, results={"p-req": PASS, "p-opt": FAIL}))
    repo.commit()
    assert repo.accept()[0] == rc.EXIT_OK
    # ... but it must be cited with its real result.
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed))
    repo.commit()
    code, out = repo.accept()
    assert code == rc.EXIT_INVALID and "does not cite p-opt as FAIL" in out


def test_record_missing_is_not_yet(repo):
    repo.report("p-req")
    repo.report("p-opt")
    repo.commit()
    code, out = repo.accept()
    assert code == rc.EXIT_NOT_YET, out
    assert "no committed maintainer record" in out


def test_uncommitted_record_is_not_yet(repo):
    repo.report("p-req")
    repo.commit()
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    code, out = repo.accept()
    assert code == rc.EXIT_NOT_YET and "not committed" in out


def test_missing_required_report_is_refused_as_not_yet(repo):
    repo.report("p-opt")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-opt": PASS}))
    repo.commit()
    code, out = repo.accept()
    assert code == rc.EXIT_NOT_YET, out
    assert "no committed qualification report for required platform p-req" in out


def test_missing_required_evidence_is_not_yet(repo):
    man = repo.man
    man["required_evidence"].append(rc.TECH_REPORT_NAME)
    repo.set_manifest(man)
    repo.reviewed = repo.commit()
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    code, out = repo.accept()
    assert code == rc.EXIT_NOT_YET, out
    assert f"required evidence {VDIR}/{rc.TECH_REPORT_NAME} is not committed" in out
    repo.write(f"{VDIR}/{rc.TECH_REPORT_NAME}", "# Technical report\n")   # allowlisted
    repo.commit()
    assert repo.accept()[0] == rc.EXIT_OK


def test_removing_required_evidence_after_review_is_refused(accepted):
    accepted.g("rm", "-q", f"{VDIR}/LIMITATIONS.md")
    accepted.commit()
    code, out = accepted.accept()
    assert code == rc.EXIT_INVALID and "LIMITATIONS.md" in out


# -- accept: refusals (exit 1) -----------------------------------------------

def _refused(r: Repo, needle: str) -> None:
    code, out = r.accept()
    assert code == rc.EXIT_INVALID, out
    assert needle in out, out


def test_report_for_wrong_commit(repo):
    repo.report("p-req")
    repo.write("code.rkt", "3\n")
    other = repo.commit("more code")
    repo.report("p-opt", commit=other)
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed))
    repo.commit()
    _refused(repo, "the qualification reports name different commits")


def test_record_names_another_commit_than_the_reports(accepted):
    accepted.write(f"{VDIR}/{rc.RECORD_NAME}", record(accepted.baseline))
    accepted.commit()
    _refused(accepted, "is not the commit the qualification reports name")


def test_reviewed_commit_not_an_ancestor(repo):
    repo.g("checkout", "-q", "-b", "side")
    repo.write("code.rkt", "side\n")
    side = repo.commit("side")
    repo.g("checkout", "-q", "-")
    repo.report("p-req", commit=side)
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(side, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, "is not an ancestor of HEAD")


def test_report_fail(repo):
    repo.report("p-req", results={"m4a": FAIL})
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": FAIL}))
    repo.commit()
    _refused(repo, "required platform p-req is FAIL (m4a FAIL)")


def test_report_with_a_not_run_check(repo):
    repo.report("p-req", results={"lic": NOT_RUN})
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": NOT_RUN}))
    repo.commit()
    _refused(repo, "required platform p-req is NOT RUN (lic NOT RUN)")


def test_report_whose_result_does_not_follow_from_its_checks(repo):
    repo.report("p-req", results={"smoke": FAIL}, result=PASS)
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, "does not follow from its checks")


def test_report_cannot_pass_a_pending_check(repo):
    man = repo.man
    man["checks"][5] = {"id": "lic", "category": "licensing", "description": "l",
                        "status": "pending-stage-F", "reason": "later"}
    repo.set_manifest(man)
    repo.reviewed = repo.commit("pending licence check")
    repo.report("p-req", results={"lic": PASS})
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, "check lic is pending-stage-F in the manifest")


@pytest.mark.parametrize("field,value,needle", [
    ("tree", "0" * 40, "tree is not the tree of commit"),
    ("version", "v0.0.1", "version is"),
    ("toolchain", dict(TC, racket_vm="cs"), "racket_vm is 'cs'"),
    ("artifacts", {"x.tgz": "0" * 64}, "records artifacts"),
    ("manifest", {"path": f"{VDIR}/release-manifest.json", "sha256": "0" * 64},
     "its manifest record does not match"),
    ("extra", 1, "unknown key 'extra'"),
])
def test_tampered_report_is_refused(repo, field, value, needle):
    repo.report("p-req", **{field: value})
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, needle)


def test_unknown_file_in_qualification(accepted):
    accepted.write(f"{VDIR}/qualification/p-other.json", "{}")
    accepted.commit()
    _refused(accepted, "is not the report of a declared platform")


def test_extra_delta_outside_allowlist(accepted):
    accepted.write("code.rkt", "after review\n")
    accepted.commit()
    _refused(accepted, "paths outside the acceptance allowlist changed since the reviewed "
                       "commit")


@pytest.mark.parametrize("rel", [f"{VDIR}/LIMITATIONS.md", f"{VDIR}/notes.md", "README.md",
                                 f"{VDIR}/qualification-extra/x.json"])
def test_any_other_path_in_the_version_directory_is_outside_the_allowlist(accepted, rel):
    accepted.write(rel, "changed\n")
    accepted.commit()
    _refused(accepted, "outside the acceptance allowlist")


def test_manifest_changed_after_review(accepted):
    man = accepted.man
    man["note"] = "edited after review"
    accepted.write(f"{VDIR}/{rc.MANIFEST_NAME}", json.dumps(man, indent=2) + "\n")
    accepted.commit()
    _refused(accepted, "a changed manifest needs a new qualification")


def test_dirty_tree(accepted):
    accepted.write("code.rkt", "uncommitted\n")
    _refused(accepted, "the tracked working tree has uncommitted changes: code.rkt")


@pytest.mark.parametrize("flag,letter", [("--skip-worktree", "S"), ("--assume-unchanged", "h")])
def test_hidden_index_flags(accepted, flag, letter):
    accepted.g("update-index", flag, "code.rkt")
    accepted.write("code.rkt", "hidden edit\n")
    _refused(accepted, "marked assume-unchanged or skip-worktree: code.rkt")


def test_template_as_record(repo):
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", rc.render_template(repo.man))
    repo.commit()
    _refused(repo, "it is the template")


def test_template_without_its_marker_line_still_refused(repo):
    repo.report("p-req")
    text = rc.render_template(repo.man).split("\n", 1)[1]
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", text)
    repo.commit()
    _refused(repo, "template placeholder lines")


def test_partly_filled_template_keeps_placeholder_lines(repo):
    repo.report("p-req")
    text = rc.render_template(repo.man).split("\n", 1)[1]
    for old, new in (("Reviewed commit: (40-hex SHA named by every qualification report)",
                      f"Reviewed commit: {repo.reviewed}"),
                     ("Decision: (ACCEPTED, or REJECTED with the reason under Notes)",
                      "Decision: ACCEPTED"),
                     ("Accepted by: (maintainer name)", "Accepted by: A. Maintainer"),
                     ("Date: (YYYY-MM-DD)", "Date: 2026-12-01"),
                     ("Limitations acknowledged: (yes, after reading LIMITATIONS.md)",
                      "Limitations acknowledged: yes")):
        text = text.replace(old, new)
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", text)
    repo.commit()
    _refused(repo, "(PASS, FAIL or NOT RUN, as in qualification/p-req.json)")


@pytest.mark.parametrize("mutate", [
    lambda t: t.replace("# Maintainer record:", "# DRAFT maintainer record:"),
    lambda t: rc.DRAFT_MARKER + " -->\n" + t,
    lambda t: t.replace("Version:", "Status: draft for review\nVersion:"),
])
def test_draft_record(accepted, mutate):
    accepted.write(f"{VDIR}/{rc.RECORD_NAME}", mutate(record(accepted.reviewed)))
    accepted.commit()
    _refused(accepted, "marked as a draft")


def test_record_of_another_version_copied(repo):
    # The older candidate's record (accepting its own reviewed commit) is
    # committed before this candidate's review; the maintainer's file for this
    # version is that record with only the version changed.
    other = "v9.9.8-rc.1"
    older = record(repo.reviewed, other)
    repo.write(f"{rc.RELEASES_REL}/{other}/{rc.RECORD_NAME}", older)
    repo.reviewed = repo.commit("older candidate's record")
    repo.report("p-req")
    repo.report("p-opt")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", older.replace(other, V))
    repo.commit()
    _refused(repo, f"it is a copy of the {other} record")
    # Byte-identical, version line included, is a copy too.
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", older)
    repo.commit()
    _refused(repo, f"it is a copy of the {other} record")


def test_symlinked_record(accepted):
    path = accepted.root / VDIR / rc.RECORD_NAME
    text = path.read_text()
    accepted.write(f"{VDIR}/{rc.TECH_REPORT_NAME}", text)
    path.unlink()
    os.symlink(rc.TECH_REPORT_NAME, path)
    accepted.commit()
    _refused(accepted, "is a symbolic link")


def test_symlinked_report(accepted):
    path = accepted.root / VDIR / "qualification" / "p-opt.json"
    path.unlink()
    os.symlink("p-req.json", path)
    accepted.commit()
    _refused(accepted, "is a symbolic link")


@pytest.mark.parametrize("field", rc.RECORD_FIELDS)
def test_missing_required_field(repo, field):
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}",
               record(repo.reviewed, results={"p-req": PASS}, **{field: None}))
    repo.commit()
    _refused(repo, f"needs exactly one '{field}:' line (found 0)")


@pytest.mark.parametrize("field,value,needle", [
    ("Decision", "REJECTED", "'Decision:' is 'REJECTED', not ACCEPTED"),
    ("Decision", "accepted", "not ACCEPTED"),
    ("Version", "v9.9.8-rc.1", "'Version:' is 'v9.9.8-rc.1'"),
    ("Date", "2026-13-01", "not a valid YYYY-MM-DD date"),
    ("Limitations acknowledged", "no", "not yes"),
    ("Accepted by", "(maintainer name)", "'Accepted by:' is empty or a placeholder"),
    ("Reviewed commit", "deadbeef", "not a 40-hex commit SHA"),
])
def test_bad_record_field(repo, field, value, needle):
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}",
               record(repo.reviewed, results={"p-req": PASS}, **{field: value}))
    repo.commit()
    _refused(repo, needle)


def test_duplicate_record_field(repo):
    repo.report("p-req")
    text = record(repo.reviewed, results={"p-req": PASS}).replace(
        "Decision: ACCEPTED\n", "Decision: ACCEPTED\nDecision: ACCEPTED\n")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", text)
    repo.commit()
    _refused(repo, "needs exactly one 'Decision:' line (found 2)")


def test_field_inside_a_comment_does_not_count(repo):
    repo.report("p-req")
    text = record(repo.reviewed, results={"p-req": PASS}, Decision=None)
    text += "\n<!--\nDecision: ACCEPTED\n-->\n"
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", text)
    repo.commit()
    _refused(repo, "comments or code fences")


def test_platform_results_must_be_cited(repo):
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={}))
    repo.commit()
    _refused(repo, "missing or empty section '## Platform results'")


def test_unknown_manifest_key_at_head(repo):
    repo.write(f"{VDIR}/{rc.MANIFEST_NAME}",
               json.dumps(dict(repo.man, surprise=True), indent=2))
    repo.commit()
    _refused(repo, "manifest: unknown key 'surprise'")


def test_wrong_schema_version_at_head(repo):
    repo.write(f"{VDIR}/{rc.MANIFEST_NAME}", json.dumps(dict(repo.man, schema_version=2)))
    repo.commit()
    _refused(repo, "schema_version is 2; this validator reads 1")


def test_stale_template_is_refused(accepted):
    accepted.write(f"{VDIR}/{rc.TEMPLATE_NAME}", "# old template\n")
    accepted.commit()
    _refused(accepted, "is not the generated template")


def test_sha256sums_must_be_empty_without_artifacts(accepted):
    accepted.write(f"{VDIR}/{rc.SUMS_NAME}", "")
    accepted.commit()
    assert accepted.accept()[0] == rc.EXIT_OK
    accepted.write(f"{VDIR}/{rc.SUMS_NAME}", f"{'0' * 64}  mdl-racket.tgz\n")
    accepted.commit()
    _refused(accepted, "SHA256SUMS is not empty, but the manifest declares no artifacts")


def test_declared_artifacts_cannot_be_accepted_yet(repo):
    repo.set_manifest(dict(repo.man, artifacts=[{"name": "x.tgz"}]))
    repo.reviewed = repo.commit()
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, "artifact rebuild and checksum verification are not implemented")


def test_moved_m4_tag_is_refused(accepted):
    accepted.g("tag", "-f", "m4-accepted", accepted.m4_reviewed)
    _refused(accepted, "tag m4-accepted is")


def test_edited_m4_record_is_refused(repo):
    repo.write(R5_RECORD, f"Maintainer acceptance: ACCEPTED\nReviewed commit: "
                          f"{repo.m4_reviewed}\nedited\n")
    repo.reviewed = repo.commit()
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, f"{R5_RECORD} differs from the M4 baseline commit")


def test_game_hash_drift_is_refused(repo):
    files = list(GAME)
    files[3] = (files[3][0], "f" * 64)
    repo.write("zork/pinned-game-manifest.rkt", game_manifest_rkt(files))
    repo.commit()
    _refused(repo, "differ from zork/pinned-game-manifest.rkt")


# -- manifest schema (pure) --------------------------------------------------

BASE = manifest("1" * 40, "2" * 40)


def test_base_manifest_is_valid():
    assert rc.manifest_problems(BASE, V) == []


@pytest.mark.parametrize("mutate,needle", [
    (lambda m: m.update(surprise=1), "manifest: unknown key 'surprise'"),
    (lambda m: m.pop("artifacts"), "missing key 'artifacts'"),
    (lambda m: m.update(schema_version=2), "schema_version is 2"),
    (lambda m: m.update(schema_version=True), "schema_version is True"),
    (lambda m: m.update(version="v1.0.0"), "the directory is"),
    (lambda m: m["m4_baseline"].update(extra=1), "m4_baseline: unknown key 'extra'"),
    (lambda m: m["platforms"][0].update(extra=1), "platforms[0]: unknown key 'extra'"),
    (lambda m: m["checks"][0].update(extra=1), "checks[0]: unknown key 'extra'"),
    (lambda m: m["checks"][0].update(status="done"), "is neither 'active' nor"),
    (lambda m: m["checks"][0].update(make="x"), "exactly one of 'make' or 'argv'"),
    (lambda m: m["checks"][6].update(make="other"), "a m4-check check runs `make m4-check`"),
    (lambda m: m["checks"][0].update(timeout_s=0), "timeout_s must be a positive number"),
    (lambda m: m["sources"]["game_files"]["files"].pop(), "must list the 13 game files"),
    (lambda m: m["platforms"][0]["checks"].remove("m4a"), "platform p-req has no m4-accept"),
    (lambda m: m["platforms"][0]["checks"].remove("lic"), "required platform p-req has no "
                                                            "licensing check"),
    (lambda m: [p.update(required=False) for p in m["platforms"]], "no platform is required"),
    (lambda m: m["platforms"][0].update(runner="laptop"), "runner must be one of"),
    (lambda m: m["platforms"][0].update(racket_vm="jit"), "racket_vm must be one of"),
    (lambda m: m["checks"].append(dict(m["checks"][0], id="unused")), "check unused is used "
                                                                      "by no platform"),
    (lambda m: m["platforms"][0]["checks"].append("nope"), "undeclared check 'nope'"),
    (lambda m: m["maintainer_acceptance"].update(required_fields=["Version"]),
     "required_fields must be"),
    (lambda m: m["maintainer_acceptance"].update(decision="OK"), "decision must be"),
    (lambda m: m["checks"].__setitem__(1, {"id": "inst", "category": "installation",
                                          "description": "d", "status": "pending-stage-F"}),
     "checks[1]: missing key 'reason'"),
])
def test_manifest_schema_refusals(mutate, needle):
    man = deepcopy(BASE)
    mutate(man)
    problems = rc.manifest_problems(man, V)
    assert any(needle in p for p in problems), problems


def test_pending_placeholder_is_valid_schema():
    man = deepcopy(BASE)
    man["checks"][1] = {"id": "inst", "category": "installation", "description": "d",
                        "status": "pending-stage-F", "reason": "Stage F"}
    assert rc.manifest_problems(man, V) == []


# -- the M4 rules (pure) -----------------------------------------------------

HEAD = "c" * 40
M4_REVIEWED = "d" * 40
BINDING = (f"{R5_ID}: maintainer record {R5_RECORD}: files other than the record, the "
           f"manifest and documentation changed since the reviewed commit "
           f"{M4_REVIEWED[:12]}: mdl/runtime/core.rkt, zork/cli.rkt")


def m4_report(accept: bool) -> dict:
    terms = {t: {"status": PASS, "reasons": []} for t in rc.M4_TECHNICAL_TERMS}
    terms["M4_ACCEPTED"] = {"status": NOT_YET, "reasons": [BINDING]}
    checks = [{"name": "sources", "status": PASS}, {"name": "test-m4-house-cellar",
                                                    "status": PASS}]
    if accept:
        checks.append({"name": rc.PER_PREFIX_TARGET, "status": PASS})
    return {"schema_version": 1, "target": "make m4-accept" if accept else "make m4-check",
            "mode": {"scenarios_only": False, "per_prefix": accept, "skip": [],
                     "require_accepted": accept, "target_timeout_s": 1800},
            "git_commit": HEAD, "git_worktree_dirty": False,
            "manifest_completeness": {"status": PASS, "problems": []},
            "checks": checks, "terms": terms, "exit_code": 3 if accept else 0,
            "regression_result": "OK", "milestone_acceptance": NOT_YET}


def accept_problems(rep):
    return rc.m4_accept_report_problems(rep, HEAD, R5_ID, R5_RECORD, M4_REVIEWED, 1800)


def test_m4_accept_exit_3_for_the_revision_binding_only_passes():
    assert accept_problems(m4_report(True)) == []


def test_m4_check_four_terms_pass():
    assert rc.m4_check_report_problems(m4_report(False), HEAD, 1800) == []


OTHER_REASONS = [
    "R5-accepted-exceptions-justified: maintainer record docs/evidence/M4/R5-MAINTAINER-RECORD.md:"
    " the tracked working tree has uncommitted changes; acceptance is computed for a committed "
    "revision only",
    "R5-accepted-exceptions-justified: maintainer record docs/evidence/M4/R5-MAINTAINER-RECORD.md:"
    " needs exactly one 'Date:' line (found 0)",
    "R5-accepted-exceptions-justified: maintainer record docs/evidence/M4/R5-MAINTAINER-RECORD.md:"
    " the manifest changed since the reviewed commit in more than the R5 maintainer_record "
    "pointer",
    "MAKE is overridden in the environment; acceptance uses the plain make",
    "the per-prefix protocol did not run and pass (the final gate is `make m4-accept`)",
    "declared checks not run: test-m3-session",
    "GAMEPLAY_RELIABILITY is NOT YET",
]


@pytest.mark.parametrize("other", OTHER_REASONS)
def test_m4_accept_any_other_reason_fails(other):
    rep = m4_report(True)
    rep["terms"]["M4_ACCEPTED"]["reasons"] = [BINDING, other]
    assert any("other than the revision binding" in p for p in accept_problems(rep))
    rep["terms"]["M4_ACCEPTED"]["reasons"] = [other]
    assert accept_problems(rep)


@pytest.mark.parametrize("reason", [
    BINDING.replace(M4_REVIEWED[:12], "e" * 12),                  # another reviewed commit
    BINDING.replace(R5_RECORD, "docs/evidence/M4/OTHER.md"),      # another record
    BINDING.split(": mdl/")[0] + ": ",                            # no changed path named
    BINDING.replace(R5_ID, "R1-scenarios"),
])
def test_m4_accept_binding_reason_must_be_exact(reason):
    rep = m4_report(True)
    rep["terms"]["M4_ACCEPTED"]["reasons"] = [reason]
    assert accept_problems(rep)


def _set(path, value):
    def f(rep):
        cur = rep
        for k in path[:-1]:
            cur = cur[k]
        cur[path[-1]] = value
    return f


@pytest.mark.parametrize("mutate", [
    _set(("exit_code",), 0),
    _set(("exit_code",), 1),
    _set(("target",), "make m4-check"),
    _set(("mode", "per_prefix"), False),
    _set(("mode", "require_accepted"), False),
    _set(("mode", "scenarios_only"), True),
    _set(("mode", "skip"), ["test-m3-session"]),
    _set(("git_commit",), "f" * 40),
    _set(("git_worktree_dirty",), True),
    _set(("git_worktree_dirty",), None),
    _set(("manifest_completeness", "status"), FAIL),
    _set(("regression_result",), "FAIL"),
    _set(("milestone_acceptance",), PASS),
    _set(("terms", "M4_ACCEPTED", "status"), PASS),
    _set(("terms", "M4_ACCEPTED", "reasons"), []),
    _set(("terms", "M4_ACCEPTED", "reasons"), [BINDING, BINDING]),
    _set(("terms", "PLAYABLE", "status"), NOT_RUN),
    _set(("terms", "FULL_COMPLETION", "status"), FAIL),
    _set(("checks",), []),
    lambda rep: rep["checks"].pop(),                               # per-prefix missing
    lambda rep: rep["checks"][1].update(status=NOT_RUN),
    lambda rep: rep.pop("terms"),
])
def test_m4_accept_rule_refusals(mutate):
    rep = m4_report(True)
    mutate(rep)
    assert accept_problems(rep)


def test_m4_accept_rule_refuses_a_missing_report():
    assert accept_problems(None)
    assert rc.m4_check_report_problems(None, HEAD, 1800)


@pytest.mark.parametrize("mutate", [
    _set(("exit_code",), 1),
    _set(("target",), "make m4-accept"),
    _set(("mode", "skip"), ["test-m3-launcher"]),
    _set(("mode", "per_prefix"), True),
    _set(("terms", "GAMEPLAY_RELIABILITY", "status"), NOT_RUN),
    _set(("git_commit",), "f" * 40),
    lambda rep: rep["checks"][0].update(status=FAIL),
])
def test_m4_check_rule_refusals(mutate):
    rep = m4_report(False)
    mutate(rep)
    assert rc.m4_check_report_problems(rep, HEAD, 1800)


def test_binding_reason_matches_what_m4_check_writes(tmp_path, monkeypatch):
    """Drift guard: build M4_ACCEPTED with scripts/m4_check.py itself on a
    revision whose only unmet requirement is the record's binding, and require
    release_check to accept exactly that reason."""
    monkeypatch.setattr(m4, "ROOT", tmp_path)
    monkeypatch.setattr(m4, "MANIFEST", tmp_path / "tests/scenarios/m4-manifest.json")
    monkeypatch.delenv("MAKE", raising=False)
    (tmp_path / "sources.lock.json").write_text(json.dumps(LOCK))
    (tmp_path / R5_RECORD).parent.mkdir(parents=True)
    (tmp_path / R5_RECORD).write_text("record\n")
    monkeypatch.setattr(m4, "git", lambda *a: "mdl/runtime/core.rkt\nzork/cli.rkt"
                        if a[0] == "diff" else "")
    monkeypatch.setattr(m4, "maintainer_record_problems", lambda path, lock: (
        m4.revision_binding_problems(M4_REVIEWED, R5_RECORD)))
    man = {"m4_plan_requirements": [{"id": R5_ID, "text": "t", "maintainer_record": R5_RECORD,
                                     "maintainer_record_policy": "p"}]}
    terms = {t: {"status": PASS} for t in rc.M4_TECHNICAL_TERMS}
    acc = m4.m4_accepted_term(terms, man, {"sources": {"status": PASS}}, {"status": PASS})
    assert acc["status"] == NOT_YET and len(acc["reasons"]) == 1, acc
    assert rc.is_m4_binding_reason(acc["reasons"][0], R5_ID, R5_RECORD, M4_REVIEWED)


# -- check (real make, fake m4 targets) --------------------------------------

def _qual(r: Repo, pid: str = "p-req") -> Path:
    return r.root / VDIR / "qualification" / f"{pid}.json"


def test_check_all_pass_then_accept(repo):
    code, out = repo.check()
    assert code == rc.EXIT_OK, out
    rep = json.loads(_qual(repo).read_text())
    assert rep["result"] == PASS and rep["commit"] == repo.reviewed
    assert [c["result"] for c in rep["checks"]] == [PASS] * 8
    m4a = next(c for c in rep["checks"] if c["id"] == "m4a")
    assert m4a["exit_code"] == 2 and m4a["m4_report"]["sha256"]
    assert "M4_CHECK_ARGS=--report" in " ".join(m4a["command"])
    plat = rc.platform_by_id(repo.man, "p-req")
    assert rc.report_problems(repo.root, rep, repo.man, plat) == []
    # The written report is what accept validates.
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    assert repo.accept()[0] == rc.EXIT_OK


def test_check_pending_placeholder_is_not_run_and_exit_3(repo):
    man = repo.man
    man["checks"][5] = {"id": "lic", "category": "licensing", "description": "l",
                        "status": "pending-stage-F", "reason": "Stage F"}
    repo.set_manifest(man)
    repo.reviewed = repo.commit()
    code, out = repo.check()
    assert code == rc.EXIT_NOT_YET, out
    rep = json.loads(_qual(repo).read_text())
    assert rep["result"] == NOT_RUN
    lic = next(c for c in rep["checks"] if c["id"] == "lic")
    assert lic["result"] == NOT_RUN and lic["command"] is None and "Stage F" in lic["reason"]
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": NOT_RUN}))
    repo.commit()
    code, out = repo.accept()
    assert code == rc.EXIT_INVALID and "required platform p-req is NOT RUN" in out


def test_check_stops_at_first_failure_and_reports_the_rest_not_run(repo):
    man = repo.man
    man["checks"][1]["argv"] = [sys.executable, "-c", "raise SystemExit(4)"]
    repo.set_manifest(man)
    repo.commit()
    code, out = repo.check()
    assert code == rc.EXIT_INVALID, out
    rep = json.loads(_qual(repo).read_text())
    results = {c["id"]: c["result"] for c in rep["checks"]}
    assert results["smoke"] == PASS and results["inst"] == FAIL and rep["result"] == FAIL
    assert all(results[c] == NOT_RUN for c in ("use", "pers", "pack", "lic", "m4c", "m4a"))
    assert next(c for c in rep["checks"] if c["id"] == "inst")["exit_code"] == 4


def test_check_keep_going_runs_everything(repo):
    man = repo.man
    man["checks"][1]["argv"] = [sys.executable, "-c", "raise SystemExit(4)"]
    repo.set_manifest(man)
    repo.commit()
    code, _ = repo.check(keep_going=True)
    rep = json.loads(_qual(repo).read_text())
    assert code == rc.EXIT_INVALID and rep["result"] == FAIL
    assert [c["result"] for c in rep["checks"]].count(PASS) == 7


@pytest.mark.parametrize("scenario,needle", [
    ("extra-reason", "other than the revision binding"),
    ("accepted", "make exit 0, expected 2"),
    ("term-not-run", "PLAYABLE is NOT RUN, not PASS"),
    ("no-report", "the m4_check report is missing"),
])
def test_check_m4_rules(repo, monkeypatch, scenario, needle):
    monkeypatch.setenv("FAKE_M4", scenario)
    code, out = repo.check(keep_going=True)
    assert code == rc.EXIT_INVALID, out
    assert needle in out


def test_check_never_judges_a_stale_m4_report(repo, monkeypatch):
    assert repo.check()[0] == rc.EXIT_OK            # leaves good reports behind
    monkeypatch.setenv("FAKE_M4", "no-report")
    code, out = repo.check(keep_going=True)
    assert code == rc.EXIT_INVALID and "the m4_check report is missing" in out


def test_check_ignores_m4_check_args_from_the_environment(repo, monkeypatch):
    monkeypatch.setenv("M4_CHECK_ARGS", "--report /nonexistent/x.json --skip test-m4-a")
    assert repo.check()[0] == rc.EXIT_OK


def test_check_refuses_dirty_tree_without_report(repo):
    repo.write("code.rkt", "dirty\n")
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "uncommitted changes: code.rkt" in out
    assert not _qual(repo).exists()


def test_check_refuses_hidden_index_flag(repo):
    repo.g("update-index", "--skip-worktree", "code.rkt")
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "skip-worktree" in out
    assert not _qual(repo).exists()


@pytest.mark.parametrize("over,needle", [
    ({"racket_version": "9.3"}, "racket_version is '9.3'"),
    ({"racket_vm": "cs"}, "racket_vm is 'cs'"),
    ({"arch": "aarch64"}, "arch is 'aarch64'"),
    ({"github_actions": True}, "runs on local"),
    ({"git": None}, "git version unknown"),
])
def test_check_refuses_another_toolchain(repo, monkeypatch, over, needle):
    monkeypatch.setattr(rc, "detect_toolchain", lambda: dict(TC, **over))
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and needle in out
    assert not _qual(repo).exists()


def test_check_refuses_an_inconsistent_manifest(repo):
    man = repo.man
    man["sources"]["pins"]["mdlzork"] = "e" * 40
    repo.set_manifest(man)
    repo.commit()
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "differ from sources.lock.json" in out
    assert not _qual(repo).exists()


def test_check_refuses_uncommitted_manifest(repo):
    (repo.root / VDIR / rc.MANIFEST_NAME).unlink()
    repo.g("rm", "-q", "--cached", f"{VDIR}/{rc.MANIFEST_NAME}")
    repo.commit()
    repo.set_manifest(manifest(repo.baseline, repo.m4_reviewed))
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "not committed at HEAD" in out


def test_check_refuses_overridden_make(repo, monkeypatch):
    monkeypatch.setenv("MAKE", "/tmp/wrapper")
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "MAKE is overridden" in out


def test_check_fails_when_a_check_modifies_tracked_files(repo):
    man = repo.man
    man["checks"][0]["argv"] = [sys.executable, "-c",
                                "open('code.rkt', 'w').write('changed by a test')"]
    repo.set_manifest(man)
    repo.commit()
    code, out = repo.check()
    rep = json.loads(_qual(repo).read_text())
    assert code == rc.EXIT_INVALID and rep["result"] == FAIL
    assert rep["checks"][-1]["id"] == "post-run-integrity"


def test_check_timeout_fails(repo):
    man = repo.man
    man["checks"][0]["argv"] = [sys.executable, "-c", "import time; time.sleep(30)"]
    man["checks"][0]["timeout_s"] = 0.5
    repo.set_manifest(man)
    repo.commit()
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "did not finish" in out


def test_check_dry_run_writes_nothing(repo):
    code, out = repo.check(dry_run=True)
    assert code == rc.EXIT_NOT_YET and "dry run" in out
    assert not _qual(repo).exists()
    assert not (repo.root / "artifacts").exists()


def test_check_unknown_platform_is_usage(repo):
    assert repo.check("p-nope")[0] == rc.EXIT_USAGE


def test_cli_usage_errors():
    assert rc.main([]) == rc.EXIT_USAGE
    assert rc.main(["check", "--version", "v1"]) == rc.EXIT_USAGE      # no --platform
    assert rc.main(["check", "--version", "nope", "--platform", "x"]) == rc.EXIT_USAGE
    assert rc.main(["accept", "--version", "v0.0.0-rc.999"]) == rc.EXIT_USAGE  # no directory


def test_template_mode(repo):
    lines: list[str] = []
    assert rc.run_template(repo.root, V, True, log=lines.append) == rc.EXIT_OK
    (repo.root / VDIR / rc.TEMPLATE_NAME).write_text("stale\n")
    assert rc.run_template(repo.root, V, True, log=lines.append) == rc.EXIT_INVALID
    assert rc.run_template(repo.root, V, False, log=lines.append) == rc.EXIT_OK
    assert (repo.root / VDIR / rc.TEMPLATE_NAME).read_text() == rc.render_template(repo.man)


# -- the committed v0.1.0-rc.1 files (no git, no Racket) ---------------------

REAL_V = "v0.1.0-rc.1"
REAL_DIR = rc.ROOT / rc.version_dir(REAL_V)


def _real_manifest() -> dict:
    return json.loads((REAL_DIR / rc.MANIFEST_NAME).read_text(encoding="utf-8"))


def test_real_manifest_is_valid_schema():
    assert rc.manifest_problems(_real_manifest(), REAL_V) == []


def test_real_manifest_agrees_with_the_repository_files():
    man = _real_manifest()
    lock = json.loads((rc.ROOT / "sources.lock.json").read_text())
    assert man["sources"]["pins"] == {k: v["commit"] for k, v in lock["sources"].items()}
    commit, entries = rc.parse_game_manifest(
        (rc.ROOT / "zork/pinned-game-manifest.rkt").read_text())
    assert commit == man["sources"]["game_files"]["commit"] == lock["sources"]["mdlzork"][
        "commit"]
    assert [(f["name"], f["sha256"]) for f in man["sources"]["game_files"]["files"]] == entries
    assert len(entries) == 13
    m4man = json.loads((rc.ROOT / "tests/scenarios/m4-manifest.json").read_text())
    (r5,) = rc.m4_r5_requirement(m4man)
    assert r5["maintainer_record"] == man["m4_baseline"]["record"]
    rec = (rc.ROOT / man["m4_baseline"]["record"]).read_text()
    assert m4._field_values(m4._visible_text(rec), "Reviewed commit") == [
        man["m4_baseline"]["record_reviewed_commit"]]


def test_real_manifest_cannot_qualify_while_placeholders_are_pending():
    """The proposed rc.1 manifest keeps packaging and licensing as
    placeholders until Stage F makes them real checks, so no platform can
    qualify yet; installation, usability and persistence are real (#214).
    Whoever makes one real changes this test in the same reviewed change."""
    man = _real_manifest()
    decl = rc.checks_by_id(man)
    makefile = (rc.ROOT / "Makefile").read_text(encoding="utf-8")
    for plat in man["platforms"]:
        pending = [c for c in plat["checks"] if decl[c]["status"] != "active"]
        assert {decl[c]["category"] for c in pending} == {"packaging", "licensing"}, plat["id"]
        for cat in ("installation", "usability", "persistence"):
            (cid,) = [c for c in plat["checks"] if decl[c]["category"] == cat]
            target = decl[cid]["make"]
            assert decl[cid]["status"] == "active" and decl[cid]["kind"] == "command"
            assert re.search(rf"^{re.escape(target)}:", makefile, re.M), target


def test_real_template_is_generated_and_refused_as_record():
    man = _real_manifest()
    text = (REAL_DIR / rc.TEMPLATE_NAME).read_text(encoding="utf-8")
    assert text == rc.render_template(man)
    problems, _ = rc.record_problems(text, man, text, {}, {})
    assert problems == ["it is the template (MAINTAINER-RECORD-TEMPLATE.md), not a record"]


# -- review findings of 2026-11-30 (PR #231) ----------------------------------

TC_CI = dict(TC, github_actions=True,
             ci={"GITHUB_RUN_ID": "123456", "GITHUB_REPOSITORY": "o/r", "GITHUB_SHA": None})


def _ci_repo(repo: Repo) -> Repo:
    """The required platform runs on GitHub Actions."""
    man = repo.man
    man["platforms"][0]["runner"] = "github-actions"
    repo.set_manifest(man)
    repo.reviewed = repo.commit("p-req on CI")
    return repo


def _ci_tc(commit: str, **ci) -> dict:
    tc = deepcopy(TC_CI)
    tc["ci"]["GITHUB_SHA"] = commit
    tc["ci"].update(ci)
    return tc


# 1. the M4 per-target timeout

def test_m4_checks_declare_their_per_target_timeout():
    man = deepcopy(BASE)
    del man["checks"][6]["m4_target_timeout_s"]
    assert any("checks[6]: missing key 'm4_target_timeout_s'" in p
               for p in rc.manifest_problems(man, V))
    man = deepcopy(BASE)
    man["checks"][0]["m4_target_timeout_s"] = 10
    assert any("checks[0]: unknown key 'm4_target_timeout_s'" in p
               for p in rc.manifest_problems(man, V))
    man = deepcopy(BASE)
    man["checks"][7]["m4_target_timeout_s"] = -1
    assert any("m4_target_timeout_s must be a positive number" in p
               for p in rc.manifest_problems(man, V))


def test_check_passes_the_m4_target_timeout(repo):
    assert repo.check()[0] == rc.EXIT_OK
    rep = json.loads(_qual(repo).read_text())
    cmds = {c["id"]: " ".join(c["command"]) for c in rep["checks"]}
    assert "--target-timeout 2400" in cmds["m4c"]
    assert "--target-timeout 7200" in cmds["m4a"]


def test_m4_rules_require_the_declared_target_timeout():
    rep = m4_report(False)
    assert rc.m4_check_report_problems(rep, HEAD, 2400)
    rep["mode"]["target_timeout_s"] = 2400.0
    assert rc.m4_check_report_problems(rep, HEAD, 2400) == []
    rep = m4_report(True)
    assert rc.m4_accept_report_problems(rep, HEAD, R5_ID, R5_RECORD, M4_REVIEWED, 7200)


# 2. RACKET pinned

def test_make_commands_pin_racket_and_the_makefile(repo):
    assert repo.check()[0] == rc.EXIT_OK
    rep = json.loads(_qual(repo).read_text())
    m4c = next(c for c in rep["checks"] if c["id"] == "m4c")["command"]
    assert m4c[:3] == ["make", "-f", "Makefile"]
    assert f"RACKET={TC['racket']}" in m4c


def test_check_refuses_another_racket_in_the_environment(repo, monkeypatch):
    monkeypatch.setenv("RACKET", "/opt/other/racket")
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "RACKET is set" in out
    assert not _qual(repo).exists()
    monkeypatch.setenv("RACKET", TC["racket"])
    assert repo.check()[0] == rc.EXIT_OK


# 3. records are read as rendered: no comments, no fences

@pytest.mark.parametrize("extra", [
    "\n<!-- unclosed comment\nDecision: REJECTED\n",
    "\n```\nDecision: REJECTED\n```\n",
    "\n~~~\nnote\n~~~\n",
    "\nstray -->\n",
    "\n````\n```\nDecision: REJECTED\n````\n",
])
def test_record_with_comments_or_fences_is_refused(accepted, extra):
    accepted.write(f"{VDIR}/{rc.RECORD_NAME}", record(accepted.reviewed) + extra)
    accepted.commit()
    _refused(accepted, "comments or code fences")


# 4. reports are tied to runs

def test_report_command_must_be_the_planned_command(repo):
    rep = repo.report("p-req")
    rep["checks"][0]["command"] = ["bash", "-c", "true"]
    repo.write(f"{VDIR}/qualification/p-req.json", json.dumps(rep))
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, "check smoke: command is not the planned command")


def test_passing_m4_check_needs_its_m4_report(repo):
    rep = repo.report("p-req")
    rep["checks"][6]["m4_report"] = None
    repo.write(f"{VDIR}/qualification/p-req.json", json.dumps(rep))
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, "check m4c: PASS without its m4_check report path and SHA-256")


def _ci_record(reviewed, run="run 123456"):
    return record(reviewed, results={"p-req": f"PASS, {run}" if run else PASS,
                                     "p-opt": PASS})


def test_ci_report_with_its_run_is_accepted(repo):
    _ci_repo(repo)
    repo.report("p-req", tc=_ci_tc(repo.reviewed))
    repo.report("p-opt")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", _ci_record(repo.reviewed))
    repo.commit()
    code, out = repo.accept()
    assert code == rc.EXIT_OK, out


@pytest.mark.parametrize("ci,needle", [
    ({"GITHUB_RUN_ID": None}, "GITHUB_RUN_ID"),
    ({"GITHUB_REPOSITORY": None}, "GITHUB_REPOSITORY"),
    ({"GITHUB_SHA": "e" * 40}, "GITHUB_SHA"),
])
def test_ci_report_must_name_its_run(repo, ci, needle):
    _ci_repo(repo)
    tc = _ci_tc(repo.reviewed, **ci)
    tc["ci"] = {k: v for k, v in tc["ci"].items() if v is not None}
    repo.report("p-req", tc=tc)
    repo.report("p-opt")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", _ci_record(repo.reviewed))
    repo.commit()
    _refused(repo, needle)


@pytest.mark.parametrize("run", [None, "run 654321"])
def test_record_must_cite_the_ci_run(repo, run):
    _ci_repo(repo)
    repo.report("p-req", tc=_ci_tc(repo.reviewed))
    repo.report("p-opt")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", _ci_record(repo.reviewed, run))
    repo.commit()
    _refused(repo, "run 123456")


def test_check_on_ci_needs_the_run_identity(repo, monkeypatch):
    _ci_repo(repo)
    monkeypatch.setattr(rc, "detect_toolchain", lambda: _ci_tc("e" * 40))
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "GITHUB_SHA" in out
    monkeypatch.setattr(rc, "detect_toolchain", lambda: _ci_tc(repo.reviewed))
    assert repo.check()[0] == rc.EXIT_OK


def test_template_asks_for_the_ci_run(repo):
    _ci_repo(repo)
    text = rc.render_template(repo.man)
    line = next(ln for ln in text.splitlines() if ln.startswith("- p-req"))
    assert "run" in line and "GitHub Actions" in line


# 5. untracked files

def test_check_refuses_untracked_files(repo):
    repo.write("tests/extra_test.rkt", "(check)\n")
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "untracked" in out and "tests/extra_test.rkt" in out
    assert not _qual(repo).exists()


@pytest.mark.parametrize("name", ["GNUmakefile", "makefile"])
def test_check_refuses_an_ignored_alternative_makefile(repo, name):
    repo.write(".git/info/exclude", f"{name}\n")
    repo.write(name, "m4-check:\n\t@true\n")
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and name in out


def test_ignored_untracked_files_are_allowed(repo):
    repo.write("artifacts/old.log", "x\n")
    assert repo.check()[0] == rc.EXIT_OK


# nits

@pytest.mark.parametrize("line", [
    "- p-req: did not PASS",
    "- p-req: PASS was expected but it is NOT YET",
    "- xp-reqy: PASS",
    "- p-req-old: PASS",
    "Results: p-req PASS",
    "- p-req: PASS, PASS",
])
def test_platform_citation_must_be_a_delimited_line(repo, line):
    repo.report("p-req")
    text = record(repo.reviewed, results={}).replace(
        "## Platform results\n\n", f"## Platform results\n\n{line}\n")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", text)
    repo.commit()
    _refused(repo, "does not cite p-req as PASS")


def test_platform_citation_with_note_in_parentheses(repo):
    repo.report("p-req")
    text = record(repo.reviewed, results={}).replace(
        "## Platform results\n\n",
        "## Platform results\n\n- p-req (required, local): PASS, reviewed in full\n")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", text)
    repo.commit()
    assert repo.accept()[0] == rc.EXIT_OK


def test_manifest_with_duplicate_keys_is_refused(repo):
    raw = json.dumps(repo.man, indent=2)
    raw = raw.replace('"note": "test"', '"note": "test", "note": "again"')
    repo.write(f"{VDIR}/{rc.MANIFEST_NAME}", raw)
    repo.commit()
    _refused(repo, "duplicate key 'note'")


@pytest.mark.parametrize("const", ["NaN", "Infinity", "-Infinity"])
def test_report_with_non_finite_numbers_is_refused(repo, const):
    rep = repo.report("p-req")
    raw = json.dumps(rep).replace('"duration_s": 1.0', f'"duration_s": {const}', 1)
    repo.write(f"{VDIR}/qualification/p-req.json", raw)
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, "is not valid JSON")


@pytest.mark.parametrize("mutate", [
    lambda m: m["platforms"][0].update(checks=[["smoke"]]),
    lambda m: m["platforms"][0].update(checks=[{"a": 1}, "smoke"]),
    lambda m: m["checks"][0].update(id=["smoke"]),
    lambda m: m["platforms"][0].update(id={"x": 1}),
    lambda m: m.update(required_evidence=[["a"]]),
    lambda m: m["sources"].update(pins=[1]),
    lambda m: m.update(platforms=[1, None]),
])
def test_manifest_problems_never_raises_on_odd_types(mutate):
    man = deepcopy(BASE)
    mutate(man)
    assert rc.manifest_problems(man, V)


def test_crlf_record_is_read(accepted):
    path = accepted.root / VDIR / rc.RECORD_NAME
    path.write_bytes(path.read_text().replace("\n", "\r\n").encode())
    accepted.commit()
    code, out = accepted.accept()
    assert code == rc.EXIT_OK, out


def test_draft_heading_rule_is_the_first_h1_only(accepted):
    text = record(accepted.reviewed) + "\n### Why the draft limitations were dropped\n\nx\n"
    accepted.write(f"{VDIR}/{rc.RECORD_NAME}", text)
    accepted.commit()
    assert accepted.accept()[0] == rc.EXIT_OK
    accepted.write(f"{VDIR}/{rc.RECORD_NAME}",
                   record(accepted.reviewed).replace("# Maintainer record:",
                                                     "# Maintainer record (draft):"))
    accepted.commit()
    _refused(accepted, "marked as a draft")


def test_m4_accept_needs_makes_error_3(repo, monkeypatch):
    monkeypatch.setenv("FAKE_M4", "crash-after-report")
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "Error 3" in out


def test_timeout_kills_the_whole_process_group(repo):
    import time
    man = repo.man
    child = ("import subprocess, sys, time; subprocess.Popen([sys.executable, '-c', "
             "\"import time; time.sleep(2); open('grandchild-ran', 'w')\"]); time.sleep(30)")
    man["checks"][0]["argv"] = [sys.executable, "-c", child]
    man["checks"][0]["timeout_s"] = 0.5
    repo.set_manifest(man)
    repo.commit()
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "did not finish" in out
    time.sleep(3)
    assert not (repo.root / "grandchild-ran").exists()


@pytest.mark.parametrize("what", ["file", "dir"])
def test_check_refuses_a_symlinked_report_destination(repo, tmp_path, what):
    target = tmp_path / "elsewhere"
    target.mkdir()
    qdir = repo.root / VDIR / "qualification"
    if what == "dir":
        os.symlink(target, qdir)
    else:
        qdir.mkdir()
        os.symlink(target / "p-req.json", qdir / "p-req.json")
    code, out = repo.check()
    assert code == rc.EXIT_INVALID and "symbolic link" in out
    assert list(target.iterdir()) == []


def _draft_limitations(repo: Repo) -> None:
    repo.write(f"{VDIR}/LIMITATIONS.md", "# Known limitations (DRAFT)\n")
    repo.reviewed = repo.commit("draft limitations")


def test_draft_evidence_is_refused_once_reports_exist(repo):
    _draft_limitations(repo)
    repo.report("p-req")
    repo.write(f"{VDIR}/{rc.RECORD_NAME}", record(repo.reviewed, results={"p-req": PASS}))
    repo.commit()
    _refused(repo, "LIMITATIONS.md is marked as a draft")


def test_draft_evidence_without_reports_stays_not_yet(repo):
    _draft_limitations(repo)
    code, out = repo.accept()
    assert code == rc.EXIT_NOT_YET, out
