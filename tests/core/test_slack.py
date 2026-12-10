"""The Slack reviewer trigger: one post per PR behind a marker comment, the port that holds the
token, and the `slack:#<channel>` config form."""

import json
import urllib.request
from collections.abc import Sequence
from dataclasses import dataclass, field
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

import config
import pytest
import slack
from effects import NO_CREDENTIAL, SLACK_ENV, Completed, RealEffects, Recording, Replay, Tool
from shadow import Request, shadow
from verbs import VERBS, Result

REPO = "acme/widget"
CHANNEL = "#pr-reviews"
TOKEN = "xoxb-not-a-real-token-4242"
URL = "https://github.com/acme/widget/pull/7"
ASKED = slack.ASKED.format(CHANNEL)
OWED = slack.OWED.format(CHANNEL)
ENTRY = {"login": "eval-reviewer[bot]", "trigger": f"slack:{CHANNEL}"}
TRACKED = {
    "people": {"example-user-007": "a@example.com", "example-user-008": "b@example.com"},
    "reviewers": {REPO: ENTRY},
}
DONE = (
    f'  - "2026-01-02T00:00:00Z by example-user-007 · Q3: do: slack post {URL} in {CHANNEL} by hand'
)


@dataclass
class Forge(RealEffects):
    viewer: str = "example-user-007"
    title: str = "Add a widget"
    state: str = "OPEN"
    draft: bool = False
    readable: bool = True
    page: int = 100
    answer: Completed = field(default_factory=lambda: Completed(0, "", ""))
    comments: list[dict[str, Any]] = field(default_factory=list)
    sent: list[tuple[str, str]] = field(default_factory=list)
    log: list[str] = field(default_factory=list)

    def comment(self, body: str, login: str) -> str:
        n = len(self.comments) + 1
        url = f"{URL}#issuecomment-{n}"
        stamp = f"2026-01-01T00:{n:02d}:00Z"
        self.comments.append(
            {"url": url, "body": body, "createdAt": stamp, "author": {"login": login}}
        )
        return url

    def run(self, tool: Tool, args: Sequence[str], cwd: Path | None = None) -> Completed:
        assert (tool, *args[:2]) == ("gh", "api", "graphql")
        if not self.readable:
            return Completed(1, "", "HTTP 502")
        fields = {k: v for k, _, v in (a.partition("=") for a in args if "=" in a)}
        if fields["query"].startswith("mutation"):
            self.log.append("comment")
            node = {"url": self.comment(fields["b"], self.viewer)}
            return Completed(
                0, json.dumps({"data": {"addComment": {"commentEdge": {"node": node}}}}), ""
            )
        start = int(fields.get("c", "0"))
        end = start + self.page
        pr = {
            "id": "PR_1",
            "url": URL,
            "title": self.title,
            "state": self.state,
            "isDraft": self.draft,
            "comments": {
                "pageInfo": {"hasNextPage": end < len(self.comments), "endCursor": str(end)},
                "nodes": self.comments[start:end],
            },
        }
        data = {"viewer": {"login": self.viewer}, "repository": {"pullRequest": pr}}
        return Completed(0, json.dumps({"data": data}), "")

    def slack(self, instance: Path, channel: str, text: str) -> Completed:
        self.log.append("slack")
        self.sent.append((channel, text))
        return self.answer


def bundle(tmp: Path, tracked: object = TRACKED, local: object = None) -> Path:
    (tmp / "instance.config.json").write_text(json.dumps(tracked), encoding="utf-8")
    if local is not None:
        (tmp / "instance.config.local.json").write_text(json.dumps(local), encoding="utf-8")
    return tmp


def go(fx: Forge, tmp: Path, mode: str, *more: str) -> tuple[int, str]:
    return slack.run(fx, tmp, [mode, REPO, "7", CHANNEL, *more])


def epoch(minute: int) -> int:
    return int(datetime(2026, 1, 1, 0, minute, tzinfo=UTC).timestamp())


def test_two_ticks_and_a_second_clone_post_once(tmp_path: Path) -> None:
    fx = Forge()
    bundle(tmp_path)
    assert go(fx, tmp_path, "state") == (0, "none\n")
    assert go(fx, tmp_path, "post") == (0, f"posted\t{URL}#issuecomment-1\n")
    assert go(fx, tmp_path, "post") == (0, "already\n")
    fx.viewer = "example-user-008"
    assert go(fx, tmp_path, "post") == (0, "already\n")
    assert fx.sent == [(CHANNEL, f"Add a widget\n{URL}")]
    assert fx.log == ["comment", "slack"]
    assert [c["body"] for c in fx.comments] == [ASKED]
    assert go(fx, tmp_path, "state") == (0, f"asked\t{epoch(1)}\n")


def test_only_a_login_of_the_bundle_authors_a_marker(tmp_path: Path) -> None:
    fx = Forge()
    bundle(tmp_path)
    fx.comment(ASKED, "example-user-009")
    fx.comment(f"> {ASKED}", "example-user-008")
    assert go(fx, tmp_path, "state") == (0, "none\n")
    assert go(fx, tmp_path, "post")[1].startswith("posted\t")
    assert len(fx.sent) == 1


def test_a_marker_past_the_first_page_still_counts(tmp_path: Path) -> None:
    fx = Forge(page=2)
    bundle(tmp_path)
    for _ in range(4):
        fx.comment("an ordinary comment", "example-user-009")
    fx.comment(ASKED, "example-user-008")
    assert go(fx, tmp_path, "post") == (0, "already\n")
    assert fx.sent == []


@pytest.mark.parametrize(
    ("state", "draft", "word"),
    [("OPEN", True, "draft"), ("CLOSED", False, "closed"), ("MERGED", False, "closed")],
)
def test_a_draft_or_closed_pr_is_not_posted(
    tmp_path: Path, state: str, draft: bool, word: str
) -> None:
    fx = Forge(state=state, draft=draft)
    bundle(tmp_path)
    assert go(fx, tmp_path, "post") == (0, f"{word}\n")
    assert (fx.sent, fx.comments) == ([], [])


def test_a_return_to_draft_never_posts_again(tmp_path: Path) -> None:
    fx = Forge()
    bundle(tmp_path)
    go(fx, tmp_path, "post")
    fx.draft = True
    assert go(fx, tmp_path, "post") == (0, "already\n")
    fx.draft = False
    assert go(fx, tmp_path, "post") == (0, "already\n")
    assert len(fx.sent) == 1


def test_a_title_is_escaped_for_slack(tmp_path: Path) -> None:
    fx = Forge(title="<!channel> a & b <https://example.com|here>\x07")
    bundle(tmp_path)
    go(fx, tmp_path, "post")
    want = "&lt;!channel&gt; a &amp; b &lt;https://example.com|here&gt; "
    assert fx.sent == [(CHANNEL, f"{want}\n{URL}")]


def test_a_failed_post_is_never_retried_and_waits_for_its_answer(tmp_path: Path) -> None:
    fx = Forge(answer=Completed(NO_CREDENTIAL, "", "no Slack credential on this machine"))
    bundle(tmp_path)
    task = tmp_path / "task.md"
    task.write_text("---\nopen_questions: [ ]\n---\n", encoding="utf-8")
    urls = f"{URL}#issuecomment-1 {URL}#issuecomment-2"
    assert go(fx, tmp_path, "post") == (1, f"failed\t{urls}\tno Slack credential on this machine\n")
    assert [c["body"] for c in fx.comments] == [ASKED, OWED]
    fx.answer = Completed(0, "", "")
    assert go(fx, tmp_path, "post", "--task", str(task)) == (1, "owed\n")
    assert go(fx, tmp_path, "state", "--task", str(task)) == (0, f"owed\t{epoch(2)}\n")
    task.write_text(f'---\nanswered_questions:\n{DONE} — x --- done"\n---\n', encoding="utf-8")
    assert go(fx, tmp_path, "state") == (0, f"owed\t{epoch(2)}\n")
    assert go(fx, tmp_path, "state", "--task", str(task)) == (0, "answered\n")
    assert go(fx, tmp_path, "post", "--task", str(task)) == (0, f"answered\t{URL}#issuecomment-3\n")
    assert go(fx, tmp_path, "state", "--task", str(task)) == (0, f"asked\t{epoch(3)}\n")
    assert go(fx, tmp_path, "post", "--task", str(task)) == (0, "already\n")
    assert fx.log.count("slack") == 1


def test_an_open_do_entry_is_not_an_answer(tmp_path: Path) -> None:
    fx = Forge()
    bundle(tmp_path)
    fx.comment(ASKED, fx.viewer)
    fx.comment(OWED, fx.viewer)
    task = tmp_path / "task.md"
    task.write_text(f'---\nopen_questions:\n{DONE} — x; answer done"\n---\n', encoding="utf-8")
    assert go(fx, tmp_path, "state", "--task", str(task)) == (0, f"owed\t{epoch(2)}\n")
    other = DONE.replace("/pull/7 ", "/pull/70 ")
    task.write_text(f'---\nanswered_questions:\n{other} — x --- done"\n---\n', encoding="utf-8")
    assert go(fx, tmp_path, "state", "--task", str(task)) == (0, f"owed\t{epoch(2)}\n")


def test_an_unreadable_pr_or_an_unconfigured_channel_posts_nothing(tmp_path: Path) -> None:
    fx = Forge(readable=False)
    bundle(tmp_path)
    assert go(fx, tmp_path, "post") == (2, "")
    assert go(fx, tmp_path, "state") == (2, "")
    fx.readable = True
    assert slack.run(fx, tmp_path, ["post", REPO, "7", "#general"]) == (4, "")
    assert slack.run(fx, tmp_path, ["post", "acme/other", "7", CHANNEL]) == (4, "")
    assert slack.run(fx, tmp_path, ["post", REPO, "seven", CHANNEL]) == (4, "")
    assert slack.run(fx, tmp_path, ["send", REPO, "7", CHANNEL]) == (4, "")
    assert (fx.sent, fx.comments) == ([], [])


class Answer:
    def __init__(self, body: bytes) -> None:
        self.body = body

    def __enter__(self) -> Answer:
        return self

    def __exit__(self, *exc: object) -> None:
        return None

    def read(self) -> bytes:
        return self.body


def web(monkeypatch: pytest.MonkeyPatch, body: bytes | Exception) -> list[urllib.request.Request]:
    seen: list[urllib.request.Request] = []

    def urlopen(request: urllib.request.Request, timeout: float = 0) -> Answer:
        seen.append(request)
        if isinstance(body, Exception):
            raise body
        return Answer(body)

    monkeypatch.setattr(urllib.request, "urlopen", urlopen)
    monkeypatch.delenv(SLACK_ENV, raising=False)
    return seen


def test_no_credential_makes_no_call(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    seen = web(monkeypatch, b'{"ok":true}')
    bundle(tmp_path, {"slackToken": TOKEN})
    done = RealEffects().slack(tmp_path, CHANNEL, "text")
    assert (done.code, seen) == (NO_CREDENTIAL, [])


def test_the_token_comes_from_the_local_file_or_the_environment(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    seen = web(monkeypatch, b'{"ok":true}')
    bundle(tmp_path, TRACKED, {"slackToken": TOKEN})
    assert RealEffects().slack(tmp_path, CHANNEL, "a title\nurl") == Completed(0, "", "")
    monkeypatch.setenv(SLACK_ENV, "xoxb-from-the-environment")
    assert RealEffects().slack(tmp_path, CHANNEL, "again") == Completed(0, "", "")
    assert [r.get_header("Authorization") for r in seen] == [
        f"Bearer {TOKEN}",
        "Bearer xoxb-from-the-environment",
    ]
    assert seen[0].full_url == "https://slack.com/api/chat.postMessage"
    assert isinstance(seen[0].data, bytes)
    assert json.loads(seen[0].data) == {"channel": CHANNEL, "text": "a title\nurl"}


@pytest.mark.parametrize(
    ("body", "why"),
    [
        (b'{"ok":false,"error":"channel_not_found"}', "Slack answered channel_not_found"),
        (b'{"ok":false,"error":"<b>' + TOKEN.encode() + b'</b>"}', "Slack answered not ok"),
        (b"not json", "the Slack call failed"),
        (OSError(f"refused for {TOKEN}"), "the Slack call failed"),
    ],
)
def test_a_failed_call_names_no_token(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, body: bytes | Exception, why: str
) -> None:
    seen = web(monkeypatch, body)
    bundle(tmp_path, TRACKED, {"slackToken": TOKEN})
    assert RealEffects().slack(tmp_path, CHANNEL, "text") == Completed(1, "", why)
    assert len(seen) == 1


def test_the_tape_holds_channel_and_text_only(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    web(monkeypatch, b'{"ok":false,"error":"not_in_channel"}')
    bundle(tmp_path, TRACKED, {"slackToken": TOKEN})
    tape = Recording(RealEffects())
    done = tape.slack(tmp_path, CHANNEL, "text")
    assert [(c.op, c.args, c.result) for c in tape.tape] == [
        ("slack", (str(tmp_path), CHANNEL, "text"), done)
    ]
    assert TOKEN not in repr(tape.tape)
    assert Replay(tape.tape).slack(tmp_path, CHANNEL, "text") == done


def test_the_slack_verb_is_never_shadowed(tmp_path: Path) -> None:
    request = Request("slack", tmp_path, "x.sh", ["post"], "", Result(0, ""), tmp_path, "2026")
    assert not VERBS["slack"].read_only
    assert shadow(Forge(), VERBS, request) == 2
    assert list(tmp_path.iterdir()) == []


def test_resolve_config_masks_the_token_in_every_mode(tmp_path: Path) -> None:
    bundle(tmp_path, TRACKED, {"slackToken": TOKEN})
    fx = RealEffects()
    answers = [
        config.resolve(fx, tmp_path, args) for args in (["slackToken"], ["--json", "slackToken"])
    ]
    answers += [config.resolve(fx, tmp_path, a) for a in (["--source", "slackToken"], ["--dump"])]
    assert answers[:3] == [(0, "***\n"), (0, '"***"\n'), (0, "local\t***\n")]
    assert "local\tslackToken\t\t***\n" in answers[3][1]
    assert TOKEN not in repr(answers)
    assert config.files(fx, "slackToken") == (("local", "instance.config.local.json"),)


@pytest.mark.parametrize(
    "trigger",
    ["slack:pr-reviews", "slack:#", "slack:#PR-Reviews", "slack:#a b", "slack:#" + "a" * 81],
)
def test_a_malformed_slack_trigger_is_unknown(tmp_path: Path, trigger: str) -> None:
    bundle(tmp_path, {"reviewers": {REPO: {"login": "eval-reviewer", "trigger": trigger}}})
    assert config.reviewer(RealEffects(), tmp_path, ["--configured", REPO]) == (2, "")
    assert config.channels(RealEffects(), tmp_path, REPO) == []


def test_a_slack_trigger_resolves_alone_and_in_a_list(tmp_path: Path) -> None:
    fx = RealEffects()
    bundle(tmp_path)
    row = f"configured\teval-reviewer\tslack:{CHANNEL}\n"
    assert config.reviewer(fx, tmp_path, ["--configured", REPO]) == (0, row)
    other = {"login": "example-user-007", "trigger": "@example-user-007 review"}
    bundle(tmp_path, {"reviewers": {REPO: [other, {**ENTRY, "waitMinutes": 90}]}})
    rows = "configured\texample-user-007\t@example-user-007 review\n" + row[:-1] + "\t90\n"
    assert config.reviewer(fx, tmp_path, ["--configured", REPO]) == (0, rows)
    assert config.channels(fx, tmp_path, REPO) == [CHANNEL]
