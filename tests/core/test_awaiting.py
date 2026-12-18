"""core.render: AWAITING.json's schema, the all-at-once rule, the hand-off sentence and the
one render function against the contract fixture."""

import json
import re
from pathlib import Path

import awaiting
import pytest
import verbs
from awaiting import Handoff, Row
from effects import RealEffects, Recording

REPO = Path(__file__).resolve().parents[2]
FIXTURES = REPO / "tests" / "fixtures" / "needs-you-block"
CONTRACT = FIXTURES / "contract.json"
VERBS = {*awaiting.REPLY_VERBS, "version", "render"}


def schema() -> object:
    return json.loads(awaiting.SCHEMA.read_text(encoding="utf-8"))


def contract() -> dict[str, object]:
    doc: dict[str, object] = json.loads(CONTRACT.read_text(encoding="utf-8"))
    return doc


def row(row_id: int, verb: str, trailer: str = "refined", **fields: object) -> Row:
    made = awaiting.rows_of(
        {"rows": [{"id": row_id, "verb": verb, "text": f"✅ **{verb}** — [T](/t.md) · {trailer}"}]}
    )[0]
    return Row(**{**made.__dict__, **fields})


def test_the_contract_fixture_is_valid() -> None:
    assert awaiting.validate(contract(), schema()) == []


@pytest.mark.parametrize("missing", ["id", "verb", "text"])
def test_a_row_without_id_verb_or_text_is_invalid(missing: str) -> None:
    raw = {"id": 1, "verb": "prom", "text": "x"}
    del raw[missing]
    errors = awaiting.validate({"rows": [raw]}, schema())
    assert errors == [f"AWAITING.json.rows[0] has no {missing}"]


@pytest.mark.parametrize(
    ("field", "value"), [("id", "7"), ("id", 0), ("id", True), ("verb", ""), ("text", 3)]
)
def test_a_required_field_of_the_wrong_shape_is_invalid(field: str, value: object) -> None:
    raw: dict[str, object] = {"id": 1, "verb": "prom", "text": "x", field: value}
    assert len(awaiting.validate({"rows": [raw]}, schema())) == 1


def test_an_optional_field_never_makes_a_row_invalid_and_a_wrong_type_reads_as_absent() -> None:
    raw = {"id": 1, "verb": "prom", "text": "x", "task": 3, "note": [], "deferred": "yes", "new": 1}
    assert awaiting.validate({"rows": [raw]}, schema()) == []
    assert awaiting.rows_of({"rows": [raw]}) == [Row(id=1, verb="prom", text="x")]


def test_a_document_that_is_not_an_object_or_has_no_rows_is_invalid() -> None:
    assert awaiting.validate([], schema()) == ["AWAITING.json is not of type object"]
    assert awaiting.validate({}, schema()) == ["AWAITING.json has no rows"]
    assert awaiting.validate({"rows": []}, None) != []


def test_zero_and_one_qualifying_rows_have_no_all_at_once_line() -> None:
    assert awaiting.all_at_once([]) is None
    assert awaiting.all_at_once([row(1, "prom")]) is None
    assert awaiting.all_at_once([row(1, "prom"), row(2, "unblock")]) is None


def test_two_qualifying_rows_have_one() -> None:
    assert awaiting.all_at_once([row(1, "prom"), row(2, "prom")]) == "prom 1 2"


@pytest.mark.parametrize(
    "excluded",
    [
        row(9, "merge", note="  > warning: a deploy run is in progress"),
        row(9, "prom", "refined (recommended: wait)"),
        row(9, "unblock"),
        row(9, "close"),
        row(9, "answer", "Q1: x (no recommendation)"),
        row(9, "grant", "Q1: a token"),
        row(9, "prom", "refined · deferred by grant · grant: not yet", deferred=True),
        row(9, "prom", "unverified · refined"),
        row(9, "prom", "stale · refined"),
        row(9, "prom", "no design yet · refined"),
        row(9, "merge", "[r#3](https://github.com/o/r/pull/3) · wait for the deploy"),
        row(9, "do"),
        row(9, "held"),
        row(9, "review", "the loop merged this gate-file PR at 0123456 (recommended: read it)"),
        row(9, "review", "D1: x (recommended: ok) · ok queued: the next tick applies it"),
    ],
)
def test_each_exclusion_leaves_its_row_out(excluded: Row) -> None:
    assert awaiting.token(excluded) is None
    assert awaiting.all_at_once([row(1, "prom"), excluded, row(2, "prom")]) == "prom 1 2"


def test_a_do_or_unblock_row_with_its_own_reply_and_recommendation_stays_out_of_the_line() -> None:
    doc = contract()
    own = [r for r in awaiting.rows_of(doc) if r.verb in ("do", "unblock") and not r.optional]
    assert {r.verb for r in own} == {"do", "unblock"}
    assert all(r.recommendation or r.reply for r in own)
    assert all(awaiting.token(r) is None for r in own)
    assert awaiting.all_at_once([row(1, "prom"), *own, row(2, "prom")]) == "prom 1 2"
    assert awaiting.all_at_once(own) is None


def test_mixed_rows_group_by_verb_in_first_appearance_order_and_range_three_in_a_row() -> None:
    rows = [
        row(4, "review", "D1: no cache (recommended: ok)"),
        row(7, "answer", "Q1: x (recommended: y)", recommendation="y"),
        row(1, "prom"),
        row(5, "review", "D2: one queue (recommended: ok)"),
        row(2, "prom"),
        row(3, "prom", "refined · [design](/d.md) · they wait on nothing"),
        row(9, "merge", "[r#3](https://github.com/o/r/pull/3)", note="  > criteria: 1 ✗"),
    ]
    assert awaiting.all_at_once(rows) == "ok 4 5; ans 7; prom 1-3; mrg 9"
    assert awaiting.ranged("prom", [12, 6, 8, 7, 9]) == "prom 6-9 12"


def test_the_render_of_the_contract_rows_is_the_stored_block_byte_for_byte() -> None:
    doc = contract()
    code, out = awaiting.render(awaiting.rows_of(doc), VERBS)
    assert (code, out) == (0, doc["rendered"])
    assert awaiting.all_at_once(awaiting.rows_of(doc)) == doc["all_at_once"]


KINDS = [
    ("do", 3, "rotate the key", "do the step — then reply done", "`done 3`"),
    ("prom", 10, "refined", "prom — no flag on it", "`prom 10`"),
    ("ans", 5, "Q1: x", "y", "`ans 5`"),
    (
        "mrg",
        20,
        "[r#3](https://github.com/o/r/pull/3) · ⚠ 1 warning",
        "mrg — cleared for merge",
        "`mrg 20`",
    ),
    ("grant", 7, "Q2: install the foo CLI", "yes, with brew", "`ans 7`"),
]


@pytest.mark.parametrize(("kind", "row_id", "ask", "recommendation", "reply"), KINDS)
def test_each_row_kind_carries_its_ask_recommendation_and_reply_on_every_surface(
    kind: str, row_id: int, ask: str, recommendation: str, reply: str
) -> None:
    doc = contract()
    _, core = awaiting.render(awaiting.rows_of(doc), VERBS)
    for surface in (core, str(doc["rendered"]), str(doc["shown"])):
        line = next(text for text in surface.split("\n") if text.startswith(f"- #{row_id} "))
        assert f" · {ask} · Recommend: {recommendation} " in line, kind
        assert line.endswith(reply), kind


def test_a_merge_or_held_rows_notes_fold_and_every_other_rows_print() -> None:
    rows = [
        row(1, "merge", command="`gh pr`", note="  > criteria: 1 ✗\n  > dependent PR"),
        row(2, "held", note="  > criteria: 1 ✗"),
        row(3, "answer", note="  > criteria: 2 ✗"),
    ]
    lines = awaiting.render(rows, VERBS)[1].split("\n")
    assert lines[2] == "`gh pr`"
    assert [line for line in lines if line.startswith("  > ")] == ["  > criteria: 2 ✗"]
    assert lines[lines.index("  > criteria: 2 ✗") - 1].startswith("- #3 ")


def test_the_shown_block_adds_the_extra_item_and_drops_the_answered_row() -> None:
    doc = contract()
    rendered, shown = str(doc["rendered"]), str(doc["shown"])
    extra = "- #31 👉 **do** — restart the stuck runner · Recommend: go — nobody else can `go 31`"
    assert ("- #9 " in rendered, "- #9 " in shown) == (True, False)
    assert (extra in rendered.split("\n"), extra in shown.split("\n")) == (False, True)


def test_a_flagged_row_renders_after_one_optional_line_with_no_reply() -> None:
    rows = [
        row(1, "prom", reply="prom 1"),
        row(2, "prom", reply="prom 2"),
        row(3, "prom", optional=True),
    ]
    code, out = awaiting.render(rows, VERBS)
    assert code == 0
    assert out.split("\n")[-3:] == ["Optional (1):", "- #3 ✅ **prom** — [T](/t.md) · refined", ""]
    assert "`prom 1 2`" in out and "recommendations: `prom 1 2`" in out
    assert awaiting.token(rows[2]) is None


def test_every_row_optional_prints_the_group_and_exit_0() -> None:
    raw = {"id": 4, "verb": "do", "text": "👉 **do** — [R](/r.md) · start it", "optional": True}
    assert awaiting.validate({"rows": [raw]}, schema()) == []
    assert awaiting.render(awaiting.rows_of({"rows": [raw]}), VERBS) == (
        0,
        f"{awaiting.HEADING}\nOptional (1):\n- #4 👉 **do** — [R](/r.md) · start it\n",
    )


def test_a_hidden_row_is_never_rendered_counted_or_tokened() -> None:
    rows = [
        row(1, "prom", reply="prom 1"),
        row(2, "prom", reply="prom 2"),
        row(3, "prom", reply="prom 3", hidden=True),
    ]
    code, out = awaiting.render(rows, VERBS)
    assert code == 0 and "- #3 " not in out and "`prom 1 2`" in out
    assert awaiting.token(rows[2]) is None
    raw = {"id": 4, "verb": "do", "text": "👉 **do** — [R](/r.md) · untried", "hidden": True}
    assert awaiting.render(awaiting.rows_of({"rows": [raw]}), VERBS) == (1, "Nothing needs you.\n")


def test_no_row_renders_the_nothing_line_and_exit_1() -> None:
    assert awaiting.render([], VERBS) == (1, "Nothing needs you.\n")


def test_the_verb_reads_the_page_the_schema_and_the_registry_and_nothing_else() -> None:
    tape = Recording(RealEffects())
    result = verbs.VERBS["render"].run(tape, REPO, [str(CONTRACT)], "")
    assert result == verbs.Result(0, str(contract()["rendered"]))
    read = {call.args[0] for call in tape.tape}
    assert {call.op for call in tape.tape} == {"read"}
    assert read == {str(verbs.REGISTRY), str(CONTRACT), str(awaiting.SCHEMA)}


def test_an_absent_page_and_an_invalid_one_have_their_own_exit_codes(tmp_path: Path) -> None:
    fx = RealEffects()
    assert awaiting.run(fx, tmp_path, [], VERBS) == (awaiting.ABSENT, "")
    page = tmp_path / awaiting.PAGE
    page.parent.mkdir()
    page.write_text('{"rows": [{"id": 1, "verb": "prom"}]}', encoding="utf-8")
    assert awaiting.run(fx, tmp_path, [], VERBS) == (
        awaiting.INVALID,
        "awaiting: AWAITING.json.rows[0] has no text\n",
    )
    page.write_text("not json", encoding="utf-8")
    assert awaiting.run(fx, tmp_path, [], VERBS)[0] == awaiting.INVALID


def handoff(text: str, prs: tuple[str, ...] = (), repo: str = "acme/app") -> Handoff:
    return Handoff(
        sentence="old",
        text=text,
        file=".loopd/.handoffs/a-b.txt",
        question="Q2",
        repo=repo,
        owner="acme",
        known=("lib",),
        prs=prs,
    )


def built(text: str, prs: tuple[str, ...] = (), repo: str = "acme/app") -> str:
    whole = awaiting.sentence(handoff(text, prs, repo), VERBS)
    return whole.removesuffix(" · then answer Q2 `done`")


@pytest.mark.parametrize(
    ("said", "shown"),
    [
        ("merge it, then reply `ans 2 3`", "merge it, then reply"),
        ("reply ans 2 3.", "reply ."),
        ("type prom 4-6; ok 9", "type"),
        ("render 3", ""),
        ("scale to ok 2 replicas", "scale to ok 2 replicas"),
        ("answer ans 2 3 once it is merged", "answer ans 2 3 once it is merged"),
        ("the plans 2 3", "the plans 2 3"),
    ],
)
def test_a_reply_token_shape_is_dropped_only_when_only_row_numbers_follow(
    said: str, shown: str
) -> None:
    assert built(said) == shown


def test_the_reply_verbs_are_reply_sh_s_list_plus_the_registry() -> None:
    source = (REPO / "plugin" / "scripts" / "reply.sh").read_text(encoding="utf-8")
    line = next(ln for ln in source.splitlines() if "ok|appr) v=ok" in ln)
    assert set(re.findall(r"[a-z]+(?=[|)])", line)) == set(awaiting.REPLY_VERBS)
    tape = Recording(RealEffects())
    verbs.VERBS["render"].run(tape, REPO, [str(CONTRACT)], "")
    assert str(verbs.REGISTRY) in {call.args[0] for call in tape.tape}


def test_a_bare_number_links_only_to_the_one_pull_request_the_task_records() -> None:
    sibling = "https://github.com/acme/lib/pull/651"
    assert built("merge #651", (sibling,)) == f"merge [lib#651]({sibling})"
    assert built("merge PR 651", (sibling,)) == f"merge PR [lib#651]({sibling})"
    assert built("merge #651") == "merge \\#651"
    assert built("merge PR #651") == "merge PR \\#651"
    two = (sibling, "https://github.com/acme/app/pull/651")
    assert built("merge #651", two) == "merge \\#651"


def test_an_explicit_repo_keeps_its_rule_and_agent_text_is_escaped() -> None:
    assert built("see lib#7 and x/y#8") == (
        "see [lib#7](https://github.com/acme/lib/pull/7) and [y#8](https://github.com/x/y/pull/8)"
    )
    assert built("see other#7") == "see other\\#7"
    assert built("[click](http://x) *now*") == "\\[click\\]\\(http://x\\) \\*now\\*"
    assert built("gh run view 1234567 -R x/y") == (
        "gh run [1234567](https://github.com/x/y/actions/runs/1234567) -R x/y"
    ).replace("run [", "run view [")


def test_a_do_row_s_sentence_is_rebuilt_and_a_row_without_a_hand_off_is_left_alone() -> None:
    plain = row(3, "do", "rotate the key")
    assert awaiting.body(plain, VERBS) == plain.text
    given = handoff("rotate the key, then reply `ans 2 3`")
    old = "rotate the key, then reply \\`ans 2 3\\` · then answer Q2 `done`"
    do = Row(
        id=3,
        verb="do",
        text=f"👉 **do** — [T](/t.md) · {old}",
        handoff=Handoff(**{**given.__dict__, "sentence": old}),
    )
    assert awaiting.body(do, VERBS) == (
        "👉 **do** — [T](/t.md) · rotate the key, then reply · then answer Q2 `done`"
    )
