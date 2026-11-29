"""`make m4-check` term logic (scripts/m4_check.py) and manifest completeness.

No Racket, no game run: the term computation is tested on fake check results,
and the completeness test reads the real Makefile, tests/scenarios/*.json and
the two declared manifests.
"""
from copy import deepcopy

import pytest

from scripts import m4_check as m
from scripts.m4_check import FAIL, NOT_RUN, NOT_YET, PASS, UNCOVERED


MANIFEST = {
    "clock": {"fixed_epoch": 250776000, "tz": "UTC"},
    "scenarios": [
        {"name": "a", "target": "test-m4-a", "scenario_file": "tests/scenarios/a.json",
         "runner_test": "tests/a_test.rkt"},
        {"name": "b", "target": "test-m4-b", "scenario_file": "tests/scenarios/b.json",
         "runner_test": "tests/b_test.rkt"},
    ],
    "persistence": [{"name": "p", "target": "test-m4-p"}],
    "playable_subchecks": [{"name": "s", "target": "test-m3-s"}],
    "playable_missing": ["a PLAYABLE gate"],
    "full_completion": {"check": None, "reason": "Phase 6"},
    "m4_plan_requirements": [
        {"id": "R1", "text": "scenarios", "satisfied_by_term": "SCENARIO_PARITY"},
        {"id": "R4", "text": "completion", "satisfied_by_term": "FULL_COMPLETION"},
    ],
    "excluded_scenario_files": [{"file": "tests/scenarios/x.json", "reason": "M3"}],
}

BRANCHES = {
    "list_status": "APPROVED test list",
    "baseline_version": 1,
    "baseline_approval": {
        "baseline_version": 1, "approved_by": "maintainer", "date": "2026-11-26",
        "decision": "test approval", "required_branches": 2,
        "required_branches_sha256":
            "22f00c632234465f3fa9aa7868d9c3c1f8a0a0eb2838446498e5aa1cf489c6ff",
    },
    "baseline_history": [{"version": 1}],
    "categories": [
        {"name": "combat", "branches": [
            {"id": "combat.one", "required": True, "checks": ["test-m4-a"]},
            {"id": "combat.two", "required": True, "checks": ["test-m4-b", "test-m4-p"]},
        ]},
    ],
    "blocking_inventory": [],
}

MAKEFILE = """\
.PHONY: test-m4-a test-m4-b
test-m4-a: sources
\t@racket tests/a_test.rkt
test-m4-b: sources
\t@racket tests/b_test.rkt
test-m4-p: sources
\t@racket tests/p_test.rkt
test-m3-s: sources
\t@raco test tests/s_test.rkt
M4_SCENARIO_TESTS := tests/a_test.rkt \\
\ttests/b_test.rkt
"""
FILES = ["tests/scenarios/a.json", "tests/scenarios/b.json", "tests/scenarios/x.json"]


def res(**statuses):
    return {t.replace("_", "-"): {"status": s} for t, s in statuses.items()}


ALL_PASS = res(test_m4_a=PASS, test_m4_b=PASS, test_m4_p=PASS, test_m3_s=PASS)


# -- SCENARIO_PARITY ---------------------------------------------------------

def test_scenario_parity_pass_only_when_every_scenario_passes():
    t = m.scenario_parity_term(MANIFEST, ALL_PASS, [])
    assert t["status"] == PASS
    assert "2 scenarios, each under one fixed clock and seed" in t["scope"]


@pytest.mark.parametrize("failing", ["test-m4-a", "test-m4-b"])
def test_any_scenario_failure_fails_scenario_parity(failing):
    results = deepcopy(ALL_PASS)
    results[failing]["status"] = FAIL
    t = m.scenario_parity_term(MANIFEST, results, [])
    assert t["status"] == FAIL


def test_unrun_scenario_is_not_run_never_pass():
    results = res(test_m4_a=PASS)
    assert m.scenario_parity_term(MANIFEST, results, [])["status"] == NOT_RUN
    results["test-m4-b"] = {"status": NOT_RUN}
    assert m.scenario_parity_term(MANIFEST, results, [])["status"] == NOT_RUN


def test_incomplete_manifest_fails_scenario_parity_even_if_all_pass():
    t = m.scenario_parity_term(MANIFEST, ALL_PASS, ["target test-m4-c missing"])
    assert t["status"] == FAIL


def test_per_prefix_failure_fails_scenario_parity():
    t = m.scenario_parity_term(MANIFEST, ALL_PASS, [], per_prefix={"status": FAIL})
    assert t["status"] == FAIL


def test_empty_scenario_list_is_never_pass():
    t = m.scenario_parity_term({**MANIFEST, "scenarios": []}, ALL_PASS, [])
    assert t["status"] == NOT_RUN


def test_persistence_is_not_a_scenario():
    results = deepcopy(ALL_PASS)
    results["test-m4-p"]["status"] = FAIL
    assert m.scenario_parity_term(MANIFEST, results, [])["status"] == PASS
    assert "p" not in m.scenario_parity_term(MANIFEST, results, [])["scenarios"]


# -- GAMEPLAY_RELIABILITY ------------------------------------------------------

def test_gameplay_reliability_pass_only_with_full_coverage_and_no_blockers():
    assert m.gameplay_reliability_term(BRANCHES, ALL_PASS)["status"] == PASS


def test_uncovered_branch_is_never_pass():
    b = deepcopy(BRANCHES)
    b["categories"][0]["branches"].append({"id": "combat.three", "required": True,
                                           "checks": []})
    t = m.gameplay_reliability_term(b, ALL_PASS)
    assert t["status"] == NOT_YET
    assert t["branches"]["combat.three"]["status"] == UNCOVERED


@pytest.mark.parametrize("status", ["PROVISIONAL (draft)", "", None])
def test_unapproved_branch_list_is_never_pass(status):
    b = deepcopy(BRANCHES)
    if status is None:
        del b["list_status"]
    else:
        b["list_status"] = status
    t = m.gameplay_reliability_term(b, ALL_PASS)
    assert t["status"] == NOT_YET
    assert any("not maintainer-approved" in r for r in t["reasons"])


def test_non_string_list_status_is_unapproved():
    b = {**deepcopy(BRANCHES), "list_status": ["APPROVED"]}
    assert m.gameplay_reliability_term(b, ALL_PASS)["status"] == NOT_YET


def test_baseline_version_must_match_history():
    b = {**deepcopy(BRANCHES), "baseline_version": 2,
         "baseline_history": [{"version": 1}]}
    problems = m.completeness_problems(MANIFEST, MAKEFILE, FILES, b)
    assert any("baseline_version" in p for p in problems)
    b["baseline_history"].append({"version": 2})
    assert not any("baseline_version" in p for p in m.completeness_problems(MANIFEST, MAKEFILE, FILES, b))


def _approved_with(extra_branch=None, **changes):
    b = deepcopy(BRANCHES)
    if extra_branch:
        b["categories"][0]["branches"].append(extra_branch)
    b.update(changes)
    return b


def test_approval_is_bound_to_the_baseline_version():
    """ADR-0063 amendment (2026-11-29): approving baseline N approves only N."""
    b = _approved_with(baseline_version=2, baseline_history=[{"version": 1}, {"version": 2}])
    assert m.approval_problems(b)
    t = m.gameplay_reliability_term(b, ALL_PASS)
    assert t["status"] == NOT_YET
    assert "branch list NOT APPROVED" in t["scope"]
    assert any("baseline v1" in r and "baseline v2" in r for r in t["reasons"])


def test_added_required_branch_is_unapproved_even_when_covered():
    """A new required branch whose check passes cannot ride on the old approval,
    with or without a version bump."""
    extra = {"id": "combat.three", "required": True, "checks": ["test-m4-a"]}
    same_version = _approved_with(extra_branch=extra)
    assert m.branch_status(extra, ALL_PASS) == PASS
    assert m.gameplay_reliability_term(same_version, ALL_PASS)["status"] == NOT_YET
    bumped = _approved_with(extra_branch=extra, baseline_version=2,
                            baseline_history=[{"version": 1}, {"version": 2}])
    assert m.gameplay_reliability_term(bumped, ALL_PASS)["status"] == NOT_YET
    # Copying the version number alone into the approval is not enough either.
    bumped["baseline_approval"]["baseline_version"] = 2
    t = m.gameplay_reliability_term(bumped, ALL_PASS)
    assert t["status"] == NOT_YET
    assert any("differ from the approved set" in r for r in t["reasons"])


def test_removed_or_renamed_required_branch_is_unapproved():
    removed = deepcopy(BRANCHES)
    removed["categories"][0]["branches"].pop()
    assert m.gameplay_reliability_term(removed, ALL_PASS)["status"] == NOT_YET
    renamed = deepcopy(BRANCHES)
    renamed["categories"][0]["branches"][1]["id"] = "combat.other"
    assert m.gameplay_reliability_term(renamed, ALL_PASS)["status"] == NOT_YET
    optional = deepcopy(BRANCHES)
    optional["categories"][0]["branches"][1]["required"] = False
    assert m.gameplay_reliability_term(optional, ALL_PASS)["status"] == NOT_YET


@pytest.mark.parametrize("approval", [
    None, "APPROVED", [], {},
    {"baseline_version": True},
    {"baseline_version": "1"},
])
def test_missing_or_malformed_approval_record_is_unapproved(approval):
    b = deepcopy(BRANCHES)
    if approval is None:
        del b["baseline_approval"]
    else:
        b["baseline_approval"] = approval
    assert m.gameplay_reliability_term(b, ALL_PASS)["status"] == NOT_YET


@pytest.mark.parametrize("field", ["approved_by", "date", "decision"])
def test_approval_record_needs_its_text_fields(field):
    for value in ("", "  ", None, 7):
        b = deepcopy(BRANCHES)
        b["baseline_approval"][field] = value
        assert m.gameplay_reliability_term(b, ALL_PASS)["status"] == NOT_YET


def test_real_next_baseline_would_be_unapproved():
    """The committed approval covers baseline v3 only: a v4, or a 37th required
    branch covered by a passing check, cannot give GAMEPLAY_RELIABILITY PASS; nor
    can v3 with the bag-drop check taken off its branch again."""
    manifest, branches = m.load_json(m.MANIFEST), m.load_json(m.BRANCHES)
    assert m.approval_problems(branches) == []
    assert branches["baseline_approval"]["baseline_version"] == 3
    every_pass = {t: {"status": PASS} for t in m.manifest_targets(manifest)}
    v3 = deepcopy(branches)
    v3["baseline_version"] = 4
    v3["baseline_history"].append({"version": 4})
    v3["blocking_inventory"] = []
    assert m.gameplay_reliability_term(v3, every_pass)["status"] == NOT_YET
    grown = deepcopy(branches)
    grown["blocking_inventory"] = []
    grown["categories"][0]["branches"].append(
        {"id": "combat.new", "required": True, "checks": ["test-m4-thief-fight"]})
    assert m.gameplay_reliability_term(grown, every_pass)["status"] == NOT_YET
    weakened = deepcopy(branches)
    weakened["blocking_inventory"] = []
    for cat in weakened["categories"]:
        for b in cat["branches"]:
            if b["id"] == "thief.stolen-objects-released":
                assert b["checks"] == ["test-m4-thief-recovery", "test-m4-thief-bag-drop"]
                b["checks"] = ["test-m4-thief-recovery"]
    assert m.gameplay_reliability_term(weakened, every_pass)["status"] == NOT_YET
    unrun = {**every_pass, "test-m4-thief-bag-drop": {"status": NOT_RUN}}
    assert m.gameplay_reliability_term(branches, unrun)["status"] == NOT_RUN
    failed = {**every_pass, "test-m4-thief-bag-drop": {"status": FAIL}}
    assert m.gameplay_reliability_term(branches, failed)["status"] == FAIL


def test_approved_branch_list_scope_names_the_baseline():
    t = m.gameplay_reliability_term(BRANCHES, ALL_PASS)
    assert "branch list APPROVED (baseline v1)" in t["scope"]


def test_open_blocking_item_is_never_pass():
    b = deepcopy(BRANCHES)
    b["blocking_inventory"] = [{"id": "INV-06", "status": "open"}]
    t = m.gameplay_reliability_term(b, ALL_PASS)
    assert t["status"] == NOT_YET
    assert t["blocking_open"] == ["INV-06"]
    b["blocking_inventory"][0]["status"] = "closed"
    assert m.gameplay_reliability_term(b, ALL_PASS)["status"] == PASS


def test_partly_run_branch_is_not_pass():
    results = res(test_m4_a=PASS, test_m4_b=PASS)  # test-m4-p never ran
    t = m.gameplay_reliability_term(BRANCHES, results)
    assert t["status"] == NOT_RUN
    assert t["branches"]["combat.two"]["status"] == NOT_RUN


def test_failing_covering_check_fails_gameplay_reliability():
    results = deepcopy(ALL_PASS)
    results["test-m4-p"]["status"] = FAIL
    assert m.gameplay_reliability_term(BRANCHES, results)["status"] == FAIL


def test_no_declared_branches_is_never_pass():
    t = m.gameplay_reliability_term({"categories": []}, ALL_PASS)
    assert t["status"] == NOT_YET


# -- PLAYABLE, FULL_COMPLETION ---------------------------------------------------

def test_playable_is_never_pass_without_a_gate():
    t = m.playable_term(MANIFEST, ALL_PASS)
    assert t["status"] == NOT_RUN
    assert any("PLAYABLE gate" in r for r in t["reasons"])


def test_failing_playable_subcheck_fails_playable():
    results = deepcopy(ALL_PASS)
    results["test-m3-s"]["status"] = FAIL
    assert m.playable_term(MANIFEST, results)["status"] == FAIL


@pytest.mark.parametrize("status", [PASS, FAIL, NOT_RUN])
def test_playable_session_gate_controls_status(status):
    manifest = {**MANIFEST, "playable_gate": {"check": "test-m4-playable-session"}}
    results = {**ALL_PASS, "test-m4-playable-session": {"status": status}}
    assert m.playable_term(manifest, results)["status"] == status
    assert "test-m4-playable-session" in m.manifest_targets(manifest)


def test_full_completion_not_run_without_a_check():
    t = m.full_completion_term(MANIFEST, ALL_PASS)
    assert t["status"] == NOT_RUN and t["reasons"] == ["Phase 6"]


def test_full_completion_requires_both_completion_routes():
    manifest = {**MANIFEST, "full_completion": {
        "check": "test-m4-complete-game", "resume_check": "test-m4-complete-game-resume"}}
    assert set(m.manifest_targets(manifest)) >= {
        "test-m4-complete-game", "test-m4-complete-game-resume"}
    results = {"test-m4-complete-game": {"status": PASS}}
    assert m.full_completion_term(manifest, results)["status"] == NOT_RUN
    results["test-m4-complete-game-resume"] = {"status": FAIL}
    assert m.full_completion_term(manifest, results)["status"] == FAIL
    results["test-m4-complete-game-resume"] = {"status": PASS}
    assert m.full_completion_term(manifest, results)["status"] == PASS
    manifest["full_completion"]["resume_check"] = manifest["full_completion"]["check"]
    assert m.full_completion_term(manifest, results)["status"] == FAIL


# -- M4_ACCEPTED and exit policy ------------------------------------------------

def _terms(**over):
    base = {n: {"status": PASS, "scope": "", "reasons": []} for n in m.TERMS[:-1]}
    for k, v in over.items():
        base[k]["status"] = v
    return base


FULL = {"results": {}, "per_prefix": {"status": PASS}}   # a full final-gate run


def acc(terms, man, results=None, per_prefix=FULL["per_prefix"]):
    return m.m4_accepted_term(terms, man, {} if results is None else results, per_prefix)


def test_m4_accepted_pass_only_when_all_four_terms_pass(record_repo):
    assert record_repo(GOOD_RECORD)["status"] == PASS
    for name in m.TERMS[:-1]:
        for s in (FAIL, NOT_RUN, NOT_YET):
            t = record_repo(GOOD_RECORD, terms=_terms(**{name: s}))
            assert t["status"] == NOT_YET, (name, s)
            assert any(name in r for r in t["reasons"])


def test_four_passing_terms_without_an_r5_requirement_never_accept():
    """A manifest that drops, renames or re-points R5 cannot be accepted."""
    t = acc(_terms(), MANIFEST)
    assert t["status"] == NOT_YET
    assert any("exactly one R5" in r for r in t["reasons"])
    renamed = deepcopy(MANIFEST)
    renamed["m4_plan_requirements"].append(
        {"id": "R-five", "text": "exceptions", "satisfied_by_term": "PLAYABLE"})
    assert acc(_terms(), renamed)["status"] == NOT_YET
    doubled = deepcopy(MANIFEST)
    doubled["m4_plan_requirements"] += [
        {"id": "R5", "text": "a", "satisfied_by_term": None, "maintainer_record": "docs/r5.md",
         "maintainer_record_policy": "ADR-0063"},
        {"id": "R5b", "text": "b", "satisfied_by_term": "PLAYABLE"}]
    assert any("exactly one R5" in r for r in acc(_terms(), doubled)["reasons"])
    unpolicied = deepcopy(MANIFEST)
    unpolicied["m4_plan_requirements"].append(
        {"id": "R5", "text": "a", "satisfied_by_term": None, "maintainer_record": "docs/r5.md"})
    assert any("exactly one R5" in r for r in acc(_terms(), unpolicied)["reasons"])


def test_real_manifest_declares_exactly_one_r5_requirement():
    reqs = m.load_json(m.MANIFEST)["m4_plan_requirements"]
    r5 = [r for r in reqs if r["id"].startswith("R5")]
    assert len(r5) == 1 and r5[0]["maintainer_record_policy"]
    assert r5[0]["satisfied_by_term"] is None


def test_overridden_make_never_accepts(record_repo, monkeypatch):
    monkeypatch.setenv("MAKE", "/tmp/wrapper")
    t = record_repo(GOOD_RECORD)
    assert t["status"] == NOT_YET and any("MAKE is overridden" in r for r in t["reasons"])


def test_child_environment_drops_make_flags(monkeypatch):
    """`make -i m4-accept` exports MAKEFLAGS=i, under which a failing recipe
    exits 0. The targets must not inherit it."""
    for name in m.SCRUBBED_ENV:
        monkeypatch.setenv(name, "i")
    monkeypatch.setenv("M4_KEEP", "1")
    env = m.child_env()
    assert not set(m.SCRUBBED_ENV) & set(env) and env["M4_KEEP"] == "1"


def test_failing_target_fails_under_inherited_ignore_errors(tmp_path, monkeypatch):
    mk = tmp_path / "mk"
    mk.write_text("bad:\n\tfalse\n", encoding="utf-8")
    monkeypatch.setenv("MAKEFLAGS", "i")
    monkeypatch.setattr(m, "ROOT", tmp_path)
    r = m.run_target("bad", ["make", "-f", str(mk), "bad"], 60, tmp_path / "logs")
    assert r["status"] == FAIL and r["exit_code"] != 0


@pytest.mark.parametrize("per_prefix", [None, {"status": NOT_RUN}, {"status": FAIL}])
def test_m4_accepted_needs_the_per_prefix_protocol(per_prefix):
    t = acc(_terms(), MANIFEST, per_prefix=per_prefix)
    assert t["status"] == NOT_YET
    assert any("m4-accept" in r for r in t["reasons"])


def test_m4_accepted_needs_every_declared_check_run():
    t = acc(_terms(), MANIFEST, results={"test-m3-s": {"status": NOT_RUN}})
    assert t["status"] == NOT_YET
    assert any("not run: test-m3-s" in r for r in t["reasons"])


def test_m4_accepted_needs_maintainer_record_for_manual_requirement():
    man = deepcopy(MANIFEST)
    man["m4_plan_requirements"].append({"id": "R5", "text": "exceptions justified",
                                        "satisfied_by_term": None,
                                        "maintainer_record": None})
    t = acc(_terms(), man)
    assert t["status"] == NOT_YET
    man["m4_plan_requirements"][-1]["maintainer_record"] = "docs/does-not-exist.md"
    assert acc(_terms(), man)["status"] == NOT_YET


def test_r5_can_never_be_satisfied_by_a_term():
    man = deepcopy(MANIFEST)
    man["m4_plan_requirements"].append({"id": "R5", "text": "exceptions justified",
                                        "satisfied_by_term": "SCENARIO_PARITY",
                                        "maintainer_record": None})
    t = acc(_terms(), man)
    assert t["status"] == NOT_YET
    assert any("may not be satisfied by a term" in r for r in t["reasons"])


LOCK = {"sources": {"mit_zork": {"commit": "d94501340842e006791fce0757dc0043b8ec8916"},
                    "mdlzork": {"commit": "bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3"}}}

GOOD_RECORD = """# M4 maintainer acceptance (R5)

Maintainer acceptance: ACCEPTED
Accepted by: the maintainer
Date: 2027-01-31
Reviewed commit: 0123456789abcdef0123456789abcdef01234567
Source pins: mit_zork d945013, mdlzork bdcd4a6

## Accepted semantic deviations
ADR-0048 SAVE record.
## Evidence
make m4-accept report.
## Scope and consequences
As listed.
## Remaining limitations
Full MDL SAVE/RESTORE (#204).
"""


@pytest.fixture
def record_repo(tmp_path, monkeypatch):
    """A fake repository where git reports the record tracked and the reviewed
    commit an ancestor, unless a test says otherwise."""
    import json as _json
    monkeypatch.setattr(m, "ROOT", tmp_path)
    (tmp_path / "sources.lock.json").write_text(_json.dumps(LOCK), encoding="utf-8")
    git_ok = {"ls-files": True, "merge-base": True}
    git_out = {"diff": "", "status": "", "ls-files": ""}
    monkeypatch.setattr(m, "MANIFEST", tmp_path / "tests/scenarios/m4-manifest.json")
    def fake_git(*a):
        if a[0] in git_out:
            return git_out[a[0]]
        return "" if git_ok.get(a[0], False) else None
    monkeypatch.setattr(m, "git", fake_git)
    monkeypatch.delenv("MAKE", raising=False)
    # `git show HEAD:<path>`: by default the committed record is the file.
    committed = {"text": None, "tracked": True}
    def fake_git_raw(*a):
        if not committed["tracked"]:
            return None
        if committed["text"] is not None:
            return committed["text"]
        try:
            return (tmp_path / a[1].split(":", 1)[1]).read_text(encoding="utf-8")
        except (OSError, UnicodeError):
            return None
    monkeypatch.setattr(m, "git_raw", fake_git_raw)
    man = deepcopy(MANIFEST)
    man["m4_plan_requirements"].append({"id": "R5", "text": "exceptions justified",
                                        "satisfied_by_term": None,
                                        "maintainer_record": "docs/r5.md",
                                        "maintainer_record_policy": "ADR-0063"})
    def run(text, name="docs/r5.md", data=None, terms=None):
        man["m4_plan_requirements"][-1]["maintainer_record"] = name
        path = tmp_path / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if data is not None:
            path.write_bytes(data)
        else:
            path.write_text(text, encoding="utf-8")
        return acc(terms or _terms(), man)
    run.git_ok = git_ok
    run.git_out = git_out
    run.committed = committed
    return run


def test_good_maintainer_record_passes(record_repo):
    assert record_repo(GOOD_RECORD)["status"] == PASS


@pytest.mark.parametrize("label,record", [
    ("missing acceptance", GOOD_RECORD.replace("Maintainer acceptance: ACCEPTED\n", "")),
    ("pending", GOOD_RECORD.replace("ACCEPTED\n", "PENDING\n", 1)),
    ("missing date", GOOD_RECORD.replace("Date: 2027-01-31\n", "")),
    ("invalid date", GOOD_RECORD.replace("2027-01-31", "2027-13-45")),
    ("short sha", GOOD_RECORD.replace("0123456789abcdef0123456789abcdef01234567", "0123456")),
    ("placeholder", GOOD_RECORD.replace("Accepted by: the maintainer", "Accepted by: (maintainer)")),
    ("empty field across newline", GOOD_RECORD.replace("Accepted by: the maintainer", "Accepted by:")),
    ("acceptance value on next line",
     GOOD_RECORD.replace("Maintainer acceptance: ACCEPTED", "Maintainer acceptance:\nACCEPTED")),
    ("contradictory acceptance",
     GOOD_RECORD + "\nMaintainer acceptance: REJECTED\n"),
    ("pins missing a lock commit", GOOD_RECORD.replace(", mdlzork bdcd4a6", "")),
    ("missing section", GOOD_RECORD.replace("## Remaining limitations\nFull MDL SAVE/RESTORE (#204).\n", "")),
    ("empty section", GOOD_RECORD.replace("make m4-accept report.\n", "")),
    ("fields only in a code fence",
     GOOD_RECORD.replace("Maintainer acceptance: ACCEPTED", "Maintainer acceptance: PENDING")
     + "\n```\nMaintainer acceptance: ACCEPTED\n```\n"),
    ("everything in an HTML comment", "<!--\n" + GOOD_RECORD + "\n-->\n"),
])
def test_bad_maintainer_records_never_pass(record_repo, label, record):
    t = record_repo(record)
    assert t["status"] == NOT_YET, label
    assert any("maintainer record docs/r5.md" in r for r in t["reasons"]), label


def test_draft_file_and_bad_encoding_never_pass(record_repo):
    assert record_repo(GOOD_RECORD, name="R5-MAINTAINER-RECORD-DRAFT.md")["status"] == NOT_YET
    t = record_repo(None, data=b"Maintainer acceptance: \xff\xfe ACCEPTED\n")
    assert t["status"] == NOT_YET and any("unreadable" in r for r in t["reasons"])


def test_record_must_be_committed_and_anchored(record_repo):
    record_repo.committed["tracked"] = False
    t = record_repo(GOOD_RECORD)
    assert t["status"] == NOT_YET and any("not committed at HEAD" in r for r in t["reasons"])
    record_repo.committed["tracked"] = True
    # Committed as PENDING, edited to ACCEPTED in the working tree only.
    record_repo.committed["text"] = GOOD_RECORD.replace("ACCEPTED", "PENDING")
    t = record_repo(GOOD_RECORD)
    assert t["status"] == NOT_YET
    assert any("differs from the record committed at HEAD" in r for r in t["reasons"])
    assert any("not ACCEPTED" in r for r in t["reasons"])
    record_repo.committed["text"] = None
    record_repo.git_ok["merge-base"] = False
    t = record_repo(GOOD_RECORD)
    assert t["status"] == NOT_YET and any("not an ancestor" in r for r in t["reasons"])


def test_accepted_revision_may_differ_from_reviewed_only_by_record_and_docs(record_repo):
    """ADR-0063 amendment (2026-11-29): the accepted commit is the reviewed
    commit plus the record, the manifest pointer and documentation."""
    record_repo.git_out["diff"] = "docs/r5.md\nREADME.md\n" \
                                  "docs/STATUS.md\ndocs/evidence/M4/M4-CHECK.md\n"
    assert record_repo(GOOD_RECORD)["status"] == PASS
    for extra in ("mdl/runtime/core.rkt", "zork/game-command.rkt", "scripts/m4_check.py",
                  "tests/historical_full_completion_test.rkt", "Makefile",
                  ".github/workflows/reference.yml",
                  "docs/evidence/M4/gameplay-branches.json",
                  "docs/evidence/M4/full-completion-reference.json", "sources.lock.json"):
        record_repo.git_out["diff"] = "docs/r5.md\n" + extra + "\n"
        t = record_repo(GOOD_RECORD)
        assert t["status"] == NOT_YET, extra
        assert any("changed since the reviewed commit" in r and extra in r for r in t["reasons"])
    record_repo.git_out["diff"] = None
    assert record_repo(GOOD_RECORD)["status"] == NOT_YET


def test_uncommitted_changes_never_accept(record_repo):
    record_repo.git_out["status"] = " M docs/r5.md"
    t = record_repo(GOOD_RECORD)
    assert t["status"] == NOT_YET and any("uncommitted changes" in r for r in t["reasons"])
    record_repo.git_out["status"] = None
    assert record_repo(GOOD_RECORD)["status"] == NOT_YET


def _real_git_repo(tmp_path, monkeypatch):
    import subprocess as sp
    def g(*a):
        sp.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid",
                "-c", "commit.gpgsign=false", *a], cwd=tmp_path, check=True,
               capture_output=True)
    monkeypatch.setattr(m, "ROOT", tmp_path)
    monkeypatch.setattr(m, "MANIFEST", tmp_path / "tests/scenarios/m4-manifest.json")
    g("init", "-q")
    (tmp_path / "code.rkt").write_text("1\n", encoding="utf-8")
    g("add", "-A"); g("commit", "-qm", "reviewed")
    sha = sp.run(["git", "rev-parse", "HEAD"], cwd=tmp_path, capture_output=True,
                 text=True, check=True).stdout.strip()
    return g, sha


def test_record_checks_against_real_git(tmp_path, monkeypatch):
    """The form tests fake git; this one runs it. Staged-only, working-tree-only
    and post-review code changes must each be refused."""
    g, sha = _real_git_repo(tmp_path, monkeypatch)
    lock = [v["commit"] for v in LOCK["sources"].values()]
    record = tmp_path / "docs" / "r5.md"
    record.parent.mkdir()
    text = GOOD_RECORD.replace("0123456789abcdef0123456789abcdef01234567", sha)
    assert sha in text
    record.write_text(text, encoding="utf-8")
    probs = m.maintainer_record_problems(record, lock)
    assert any("not committed at HEAD" in p for p in probs)          # untracked
    g("add", "-A")
    assert any("not committed at HEAD" in p for p in m.maintainer_record_problems(record, lock))  # staged only
    g("commit", "-qm", "record")
    assert m.maintainer_record_problems(record, lock) == []
    record.write_text(text + "\nextra\n", encoding="utf-8")       # uncommitted edit
    probs = m.maintainer_record_problems(record, lock)
    assert any("differs from the record committed" in p for p in probs)
    assert any("uncommitted changes" in p for p in probs)
    record.write_text(text, encoding="utf-8")
    assert m.maintainer_record_problems(record, lock) == []
    (tmp_path / "code.rkt").write_text("2\n", encoding="utf-8")    # code after review
    g("commit", "-qam", "late change")
    probs = m.maintainer_record_problems(record, lock)
    assert any("changed since the reviewed commit" in p and "code.rkt" in p for p in probs)


def test_record_must_be_markdown_under_docs(record_repo, tmp_path):
    """The binding exempts the record's path, so that path may not name a
    code, test or data file, or a symlink (fix review F1)."""
    for name in ("r5.md", "tests/other_test.rkt", "docs/evidence/M4/data.json",
                 "scripts/r5.md"):
        t = record_repo(GOOD_RECORD, name=name)
        assert t["status"] == NOT_YET, name
        assert any("Markdown file under docs/" in r for r in t["reasons"]), name
    assert record_repo(GOOD_RECORD)["status"] == PASS
    target = tmp_path / "docs" / "r5.md"
    link = tmp_path / "docs" / "link.md"
    link.symlink_to(target)
    man_name = "docs/link.md"
    path = tmp_path / man_name
    probs = m.maintainer_record_problems(path, [v["commit"] for v in LOCK["sources"].values()])
    assert any("symbolic link" in p for p in probs)


def test_hidden_index_flags_never_accept(record_repo):
    record_repo.git_out["ls-files"] = "H README.md\nh tests/x_test.rkt\n"
    t = record_repo(GOOD_RECORD)
    assert t["status"] == NOT_YET and any("assume-unchanged" in r for r in t["reasons"])
    record_repo.git_out["ls-files"] = "H README.md\nS mdl/loader.rkt\n"
    assert record_repo(GOOD_RECORD)["status"] == NOT_YET
    record_repo.git_out["ls-files"] = "H README.md\n"
    assert record_repo(GOOD_RECORD)["status"] == PASS


def test_manifest_may_change_only_in_the_record_pointer(tmp_path, monkeypatch):
    """Real git: after the reviewed commit the manifest may gain the R5 record
    pointer and nothing else; a rename to docs/*.md shows as a deletion; an
    assume-unchanged edit is refused (fix review F1, F3, F4)."""
    import json as _json
    g, _ = _real_git_repo(tmp_path, monkeypatch)
    lock = [v["commit"] for v in LOCK["sources"].values()]
    man_path = tmp_path / "tests/scenarios/m4-manifest.json"
    man_path.parent.mkdir(parents=True)
    man = {"scenarios": [{"name": "a"}],
           "m4_plan_requirements": [{"id": "R5", "maintainer_record": None,
                                     "maintainer_record_policy": "ADR-0063"}]}
    man_path.write_text(_json.dumps(man), encoding="utf-8")
    (tmp_path / "tests/big_test.rkt").write_text("(check)\n" * 40, encoding="utf-8")
    g("add", "-A"); g("commit", "-qm", "reviewed with manifest")
    import subprocess as sp
    sha = sp.run(["git", "rev-parse", "HEAD"], cwd=tmp_path, capture_output=True,
                 text=True, check=True).stdout.strip()
    record = tmp_path / "docs" / "r5.md"
    record.parent.mkdir()
    record.write_text(GOOD_RECORD.replace("0123456789abcdef0123456789abcdef01234567", sha),
                      encoding="utf-8")
    man["m4_plan_requirements"][0]["maintainer_record"] = "docs/r5.md"
    man_path.write_text(_json.dumps(man), encoding="utf-8")
    g("add", "-A"); g("commit", "-qm", "record and pointer")
    assert m.maintainer_record_problems(record, lock) == []
    man["scenarios"] = []                                   # anything else in the manifest
    man_path.write_text(_json.dumps(man), encoding="utf-8")
    g("commit", "-qam", "manifest drift")
    probs = m.maintainer_record_problems(record, lock)
    assert any("more than the R5" in p for p in probs)
    man["scenarios"] = [{"name": "a"}]
    man_path.write_text(_json.dumps(man), encoding="utf-8")
    g("commit", "-qam", "manifest back")
    assert m.maintainer_record_problems(record, lock) == []
    g("mv", "tests/big_test.rkt", "docs/big.md")            # a deletion hidden as a rename
    g("commit", "-qm", "rename")
    probs = m.maintainer_record_problems(record, lock)
    assert any("tests/big_test.rkt" in p for p in probs)
    g("mv", "docs/big.md", "tests/big_test.rkt"); g("commit", "-qm", "rename back")
    assert m.maintainer_record_problems(record, lock) == []
    g("update-index", "--assume-unchanged", "code.rkt")
    (tmp_path / "code.rkt").write_text("hidden edit\n", encoding="utf-8")
    probs = m.maintainer_record_problems(record, lock)
    assert any("assume-unchanged" in p for p in probs)


def test_real_draft_never_counts():
    draft = m.ROOT / "docs/evidence/M4/R5-MAINTAINER-RECORD-DRAFT.md"
    assert draft.is_file()
    assert m.maintainer_record_problems(draft, check_git=False)


def test_m4_accepted_without_requirements_is_not_pass():
    man = {**MANIFEST, "m4_plan_requirements": []}
    assert acc(_terms(), man)["status"] == NOT_YET


def test_compute_terms_on_real_shape_never_accepts_today():
    terms = m.compute_terms(MANIFEST, BRANCHES, ALL_PASS, [])
    assert list(terms) == list(m.TERMS)
    assert terms["SCENARIO_PARITY"]["status"] == PASS
    assert terms["PLAYABLE"]["status"] == NOT_RUN
    assert terms["FULL_COMPLETION"]["status"] == NOT_RUN
    assert terms["M4_ACCEPTED"]["status"] == NOT_YET


def test_exit_policy():
    terms = m.compute_terms(MANIFEST, BRANCHES, ALL_PASS, [])
    checks = [{"status": PASS}]
    assert m.exit_code(terms, checks, []) == m.EXIT_OK
    assert m.exit_code(terms, checks, [], require_accepted=True) == m.EXIT_NOT_ACCEPTED
    assert m.exit_code(terms, [{"status": FAIL}], []) == m.EXIT_FAIL
    assert m.exit_code(terms, checks, ["problem"]) == m.EXIT_FAIL
    failing = deepcopy(ALL_PASS)
    failing["test-m4-a"]["status"] = FAIL
    t2 = m.compute_terms(MANIFEST, BRANCHES, failing, [])
    assert m.exit_code(t2, checks, [], require_accepted=True) == m.EXIT_FAIL


# -- completeness (fake repository) ---------------------------------------------

def test_completeness_clean_fake_repo():
    assert m.completeness_problems(MANIFEST, MAKEFILE, FILES, BRANCHES) == []


def test_new_m4_target_not_in_manifest_is_reported():
    mk = MAKEFILE + "test-m4-new: sources\n\t@racket tests/new_test.rkt\n"
    probs = m.completeness_problems(MANIFEST, mk, FILES, BRANCHES)
    assert any("test-m4-new" in p for p in probs)


def test_new_scenario_file_not_in_manifest_is_reported():
    probs = m.completeness_problems(MANIFEST, MAKEFILE, FILES + ["tests/scenarios/new.json"],
                                    BRANCHES)
    assert any("new.json" in p for p in probs)


def test_branch_citing_undeclared_check_is_reported():
    b = deepcopy(BRANCHES)
    b["categories"][0]["branches"][0]["checks"] = ["test-m4-ghost"]
    probs = m.completeness_problems(MANIFEST, MAKEFILE, FILES, b)
    assert any("test-m4-ghost" in p for p in probs)


def test_runner_list_drift_is_reported():
    mk = MAKEFILE.replace("\\\n\ttests/b_test.rkt", "")
    probs = m.completeness_problems(MANIFEST, mk, FILES, BRANCHES)
    assert any("M4_SCENARIO_TESTS" in p for p in probs)


def test_makefile_parsing_helpers():
    assert {"test-m4-a", "test-m4-b", "test-m4-p", "test-m3-s"} <= m.makefile_targets(MAKEFILE)
    assert "M4_SCENARIO_TESTS" not in m.makefile_targets(MAKEFILE)
    assert m.makefile_list_var(MAKEFILE, "M4_SCENARIO_TESTS") == ["tests/a_test.rkt",
                                                                 "tests/b_test.rkt"]
    assert "tests/b_test.rkt" in m.makefile_recipe(MAKEFILE, "test-m4-b")
    assert "tests/a_test.rkt" not in m.makefile_recipe(MAKEFILE, "test-m4-b")


# -- completeness (the real repository) -------------------------------------------

def test_real_manifest_is_complete():
    """Every test-m4-* target and every tests/scenarios/*.json file is declared."""
    manifest, branches = m.load_json(m.MANIFEST), m.load_json(m.BRANCHES)
    files = sorted(m.rel(p) for p in m.SCENARIO_DIR.glob("*.json"))
    makefile = m.MAKEFILE.read_text(encoding="utf-8")
    assert m.completeness_problems(manifest, makefile, files, branches) == []
    targets = m.makefile_targets(makefile)
    declared = m.manifest_targets(manifest)
    assert {t for t in targets if t.startswith("test-m4-")} <= set(declared)
    assert declared["test-m4-replay-persistence"] == "persistence"


def test_real_branch_list_passes_only_with_every_check_and_never_accepts():
    """With every declared check passing, the approved baseline gives
    GAMEPLAY_RELIABILITY PASS (INV-06 resolved by #172 C3); a re-opened
    blocker, an unrun or failed covering check each prevent it, and
    M4_ACCEPTED still needs the maintainer's R5 record."""
    manifest, branches = m.load_json(m.MANIFEST), m.load_json(m.BRANCHES)
    every_pass = {t: {"status": PASS} for t in m.manifest_targets(manifest)}
    terms = m.compute_terms(manifest, branches, every_pass, [])
    assert terms["SCENARIO_PARITY"]["status"] == PASS
    assert branches["blocking_inventory"] == []
    assert "INV-06" in {i["id"] for i in branches["resolved_inventory"]}
    assert terms["GAMEPLAY_RELIABILITY"]["status"] == PASS
    reopened = {**branches, "blocking_inventory": [{"id": "INV-06", "status": "open"}]}
    assert m.compute_terms(manifest, reopened, every_pass, [])["GAMEPLAY_RELIABILITY"]["status"] == NOT_YET
    for target in ("test-m4-game-persistence", "test-m4-playable-session",
                   "test-m4-full-completion"):
        unrun = {**every_pass, target: {"status": NOT_RUN}}
        assert m.compute_terms(manifest, branches, unrun, [])["GAMEPLAY_RELIABILITY"]["status"] \
            in (NOT_RUN, NOT_YET)
    assert terms["PLAYABLE"]["status"] == PASS
    missing_gate = {**every_pass, manifest["playable_gate"]["check"]: {"status": NOT_RUN}}
    assert m.compute_terms(manifest, branches, missing_gate, [])["PLAYABLE"]["status"] == NOT_RUN
    assert terms["FULL_COMPLETION"]["status"] == PASS
    for key in ("check", "resume_check"):
        target = manifest["full_completion"][key]
        omitted = {**every_pass, target: {"status": NOT_RUN}}
        assert m.compute_terms(manifest, branches, omitted, [])["FULL_COMPLETION"]["status"] == NOT_RUN
    failed = {**every_pass, "test-m4-thief-recovery": {"status": FAIL}}
    assert m.compute_terms(manifest, branches, failed, [])["GAMEPLAY_RELIABILITY"]["status"] == FAIL
    assert terms["M4_ACCEPTED"]["status"] == NOT_YET
    # The baseline follows the maintainer-approved versioning procedure. R5 has no
    # maintainer record yet, so M4_ACCEPTED cannot be PASS whatever passes.
    assert m.list_approved(branches)
    assert branches["baseline_version"] == 3
    required = [b for c in branches["categories"] for b in c["branches"]
                if b.get("required", True)]
    assert len(required) == 36
    # This test must hold unchanged at the acceptance commit, so it does not
    # assert that the record is absent: without a record R5 is unmet; with one,
    # whatever the checker says about it is what decides (every_pass has no
    # per-prefix run, so M4_ACCEPTED is NOT YET here either way).
    r5 = [r for r in manifest["m4_plan_requirements"] if r["id"].startswith("R5")]
    assert len(r5) == 1 and r5[0]["satisfied_by_term"] is None
    if r5[0]["maintainer_record"] is None:
        assert any("R5" in r for r in terms["M4_ACCEPTED"]["reasons"])
    for name in ("combat", "death-and-recovery", "timers", "objects", "scoring",
                 "save-load"):
        assert name in {c["name"] for c in branches["categories"]}
