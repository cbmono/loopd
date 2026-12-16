"""core.forge on the recorded fixtures, replayed through the effects port's fake."""

import json
from pathlib import Path

import forge
import pytest
from effects import Call, Completed, Replay, ReplayMismatch

FIXTURES = Path(__file__).resolve().parent.parent / "fixtures" / "forge"
GATE = forge.PLUGIN / "scripts" / "required-checks.sh"


def tape(case: str) -> list[Call]:
    calls = json.loads((FIXTURES / case / "core.json").read_text(encoding="utf-8"))
    return [
        Call("run", ("gh", "", *c["args"]), Completed(c["code"], c["out"], c["err"])) for c in calls
    ]


def asks(case: str) -> list[forge.Ask]:
    rows = (FIXTURES / case / "asks.tsv").read_text(encoding="utf-8").splitlines()
    return [forge.Ask(u, r, t, tuple(o.split())) for u, r, t, o in (x.split("\t") for x in rows)]


def test_five_recorded_prs_replay_from_one_request() -> None:
    fx = Replay(tape("recorded"))
    read = forge.read_prs(fx, asks("recorded"), None)
    assert fx.done
    assert len(fx.tape) == 1
    assert not read.causes
    assert not read.truncated
    out = forge.rows(read, asks("recorded")).splitlines()
    assert [row.split("\t")[0] for row in out] == [a.url for a in asks("recorded")]
    assert all(row.split("\t")[1].split()[0] == "MERGED" for row in out)


def test_one_follow_up_page_completes_threads_and_contexts() -> None:
    fx = Replay(tape("paged"))
    read = forge.read_prs(fx, asks("paged"), None)
    assert fx.done
    node = read.nodes[asks("paged")[0].url]
    assert len(node["reviewThreads"]["nodes"]) == 150
    assert forge.why(node) == ""
    assert "\tCAUSE\t" not in forge.rows(read, asks("paged"))


def test_past_the_bound_the_read_is_truncated_and_every_row_fails_closed() -> None:
    read = forge.read_prs(Replay(tape("truncated")), asks("truncated"), None)
    url = asks("truncated")[0].url
    assert read.truncated == {url}
    assert forge.rows(read, asks("truncated")) == (
        f"{url}\tCAUSE\tgh PR query for {url}: "
        "250 review threads, 200 read (truncated at 2 pages)\n"
    )


def test_a_query_the_tape_does_not_hold_is_refused() -> None:
    with pytest.raises(ReplayMismatch):
        forge.read_prs(Replay(tape("recorded")), asks("recorded")[:1], None)


def test_the_cache_is_skipped_for_a_gate_caller_or_no_tick(tmp_path: Path) -> None:
    gate = GATE.read_text(encoding="utf-8")
    fx = Replay([Call("read", (str(GATE),), gate), Call("read", (str(GATE),), gate)])
    tick = "tick-20261208T120000Z-ab12"
    assert forge.cache_dir(fx, tmp_path, "scripts/review-rounds.sh", tick) is None
    assert forge.cache_dir(fx, tmp_path, "scripts/tick-delta.sh", tick) == (
        tmp_path / ".loopd" / ".forge" / tick
    )
    assert forge.cache_dir(Replay([]), tmp_path, "scripts/tick-delta.sh", "-") is None
    unreadable = Replay([Call("read", (str(GATE),), None)])
    assert forge.cache_dir(unreadable, tmp_path, "scripts/tick-delta.sh", tick) is None


def test_a_bad_argument_list_is_a_usage_error(tmp_path: Path) -> None:
    fx = Replay([])
    assert forge.lines(fx, tmp_path, ["--caller", "x", "--tick", "-"]) == (2, "")
    assert forge.lines(fx, tmp_path, ["--caller", "x", "--tick", "nope", "u", "-", "", ""]) == (
        2,
        "",
    )


def test_a_failed_batch_inside_a_tick_answers_the_first_cause(tmp_path: Path) -> None:
    cache = tmp_path / ".loopd" / ".forge" / "tick-20261209T120000Z-ab12"
    prs = asks("recorded")
    query = tape("recorded")[0]
    failed = Call("run", query.args, Completed(1, "", "HTTP 403: API rate limit exceeded"))
    ignore = cache.parent / ".gitignore"
    fx = Replay(
        [Call("read", (str(cache / f"{a.key}.json"),), None) for a in prs]
        + [failed, Call("read", (str(ignore),), None), Call("write", (str(ignore), "*\n"), None)]
    )
    read = forge.read_prs(fx, prs, cache)
    assert fx.done
    assert forge.rows(read, prs) == (
        f"{prs[0].url}\tCAUSE\tgh PR query failed for {prs[0].url}: "
        "HTTP 403: API rate limit exceeded\n"
    )


def test_a_required_ask_reads_created_at_and_its_own_reviews() -> None:
    url = "https://github.com/acme/widget/pull/1"
    ask = forge.Ask(url, "example-user-008", forge.REQUIRED, ())
    assert forge.REVIEWED in forge.query([url], {url})
    assert forge.REVIEWED not in forge.query([url])

    def wait(*nodes: dict[str, object]) -> str:
        pr = {
            "createdAt": "2020-06-01T00:00:00Z",
            "reviewed": {"nodes": list(nodes)},
            "ready": {"nodes": ready},
        }
        return forge.required_wait(pr, ask.reviewer)

    def review(who: str, body: str, state: str = "COMMENTED") -> dict[str, object]:
        at = "2020-06-01T00:01:00Z"
        return {"author": {"login": who}, "body": body, "state": state, "submittedAt": at}

    ready: list[dict[str, object]] = []
    none = "required:example-user-008 1590969600 - -"
    seen = "required:example-user-008 1590969600 example-user-008 1590969660"
    assert wait() == none
    assert wait(review("other", "Fine.")) == none
    assert wait(review("Example-User-008", " ")) == none
    assert wait(review("Example-User-008[bot]", "Fine.")) == seen
    assert wait(review("example-user-008", "", "APPROVED")) == seen
    ready.append({"createdAt": "2020-06-01T02:00:00Z"})
    assert wait() == "required:example-user-008 1590976800 - -"
    assert forge.required_wait({"createdAt": "2020-06-01T00:00:00Z"}, "x") == "required:x - - -"


def test_a_cached_node_without_the_reviews_is_read_again_for_a_required_ask(
    tmp_path: Path,
) -> None:
    ask = forge.Ask("https://github.com/acme/widget/pull/1", "x", forge.REQUIRED, ())
    path = tmp_path / f"{ask.key}.json"
    fx = Replay([Call("read", (str(path),), '{"state": "OPEN"}')])
    with pytest.raises(ReplayMismatch):
        forge.read_prs(fx, [ask], tmp_path)
