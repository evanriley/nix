import importlib.util
import io
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path
from types import ModuleType
from typing import Self

import pytest


def load_ci_trigger() -> ModuleType:
    try:
        import ci_trigger

        return ci_trigger
    except ModuleNotFoundError:
        path = Path(__file__).with_name("ci-trigger.py")
        spec = importlib.util.spec_from_file_location("ci_trigger", path)
        assert spec is not None and spec.loader is not None
        module = importlib.util.module_from_spec(spec)
        sys.modules["ci_trigger"] = module
        spec.loader.exec_module(module)
        return module


ci_trigger = load_ci_trigger()

TEST_TOKEN = "bkua_test_token_value"


class FakeResponse:
    def __init__(self, body: bytes) -> None:
        self._stream = io.BytesIO(body)

    def read(self, size: int = -1) -> bytes:
        return self._stream.read(size)

    def __enter__(self) -> Self:
        return self

    def __exit__(self, *_args: object) -> None:
        return None


def make_token_file(tmp_path: Path) -> Path:
    token_file = tmp_path / "buildkite-rest-token"
    token_file.write_text(TEST_TOKEN + "\n", encoding="utf-8")
    return token_file


def test_cancel_superseded_main_builds_cancels_in_flight_merge_builds(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    token_file = make_token_file(tmp_path)
    monkeypatch.setattr(ci_trigger, "TOKEN_PATH", str(token_file))
    calls: list[tuple[str, str, bytes | None]] = []

    def fake_urlopen(req: urllib.request.Request, timeout: float = 30) -> FakeResponse:
        del timeout
        calls.append((req.get_method(), req.full_url, req.data))
        if req.get_method() == "GET":
            payload = [
                {"number": 101, "env": {"GERRIT_MERGE": "1"}},
                {"number": 102, "env": {"GERRIT_MERGE": "1", "CI_FULL": ""}},
            ]
            return FakeResponse(json.dumps(payload).encode("utf-8"))
        return FakeResponse(b"{}")

    monkeypatch.setattr(ci_trigger.urllib.request, "urlopen", fake_urlopen)
    ci_trigger.cancel_superseded_main_builds()

    assert calls == [
        (
            "GET",
            f"{ci_trigger.API}?branch=main&state[]=scheduled&state[]=running",
            None,
        ),
        ("PUT", f"{ci_trigger.API}/101/cancel", b""),
        ("PUT", f"{ci_trigger.API}/102/cancel", b""),
    ]


def test_cancel_superseded_main_builds_skips_full_and_non_merge_builds(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    token_file = make_token_file(tmp_path)
    monkeypatch.setattr(ci_trigger, "TOKEN_PATH", str(token_file))
    calls: list[tuple[str, str]] = []

    def fake_urlopen(req: urllib.request.Request, timeout: float = 30) -> FakeResponse:
        del timeout
        calls.append((req.get_method(), req.full_url))
        if req.get_method() == "GET":
            payload = [
                {"number": 201, "env": {"GERRIT_MERGE": "1", "CI_FULL": "1"}},
                {"number": 202, "env": {"CI_FULL": "1"}},
                {"number": 203, "env": {}},
                {"number": 204, "env": None},
                {"number": True, "env": {"GERRIT_MERGE": "1"}},
                {"number": 205, "env": {"GERRIT_MERGE": "1"}},
            ]
            return FakeResponse(json.dumps(payload).encode("utf-8"))
        return FakeResponse(b"{}")

    monkeypatch.setattr(ci_trigger.urllib.request, "urlopen", fake_urlopen)
    ci_trigger.cancel_superseded_main_builds()

    assert calls == [
        ("GET", f"{ci_trigger.API}?branch=main&state[]=scheduled&state[]=running"),
        ("PUT", f"{ci_trigger.API}/205/cancel"),
    ]


def test_cancel_superseded_main_builds_tolerates_list_and_cancel_errors(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    token_file = make_token_file(tmp_path)
    monkeypatch.setattr(ci_trigger, "TOKEN_PATH", str(token_file))

    def fail_list(req: urllib.request.Request, timeout: float = 30) -> FakeResponse:
        del req, timeout
        raise urllib.error.URLError("network down")

    monkeypatch.setattr(ci_trigger.urllib.request, "urlopen", fail_list)
    ci_trigger.cancel_superseded_main_builds()
    assert "listing in-flight main builds" in capsys.readouterr().err

    canceled: list[str] = []

    def fail_first_cancel(
        req: urllib.request.Request, timeout: float = 30
    ) -> FakeResponse:
        del timeout
        if req.get_method() == "GET":
            payload = [
                {"number": 301, "env": {"GERRIT_MERGE": "1"}},
                {"number": 302, "env": {"GERRIT_MERGE": "1"}},
            ]
            return FakeResponse(json.dumps(payload).encode("utf-8"))
        if req.full_url.endswith("/301/cancel"):
            raise urllib.error.HTTPError(req.full_url, 422, "cannot cancel", {}, None)
        canceled.append(req.full_url)
        return FakeResponse(b"{}")

    monkeypatch.setattr(ci_trigger.urllib.request, "urlopen", fail_first_cancel)
    ci_trigger.cancel_superseded_main_builds()
    assert canceled == [f"{ci_trigger.API}/302/cancel"]
    assert "canceling superseded main build 301 failed" in capsys.readouterr().err


def test_dispatch_ref_updated_cancels_superseded_before_triggering(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    order: list[str] = []

    def fake_cancel() -> None:
        order.append("cancel")

    def fake_trigger(
        commit: str, branch: str, message: str, env: dict[str, object]
    ) -> str:
        order.append(f"trigger:{commit}:{branch}:{message}:{env.get('GERRIT_MERGE')}")
        return "https://buildkite.com/example/1"

    def fake_sweep() -> None:
        order.append("sweep")

    monkeypatch.setattr(ci_trigger, "cancel_superseded_main_builds", fake_cancel)
    monkeypatch.setattr(ci_trigger, "trigger", fake_trigger)
    monkeypatch.setattr(ci_trigger, "sweep_autosubmit", fake_sweep)

    handler = object.__new__(ci_trigger.Handler)
    handler.dispatch(
        {
            "type": "ref-updated",
            "refUpdate": {
                "project": "maybe",
                "refName": "refs/heads/main",
                "oldRev": "a" * 40,
                "newRev": "b" * 40,
            },
        }
    )

    assert order == [
        "cancel",
        f"trigger:{'b' * 40}:main:{'b' * 12} on main:1",
        "sweep",
    ]
