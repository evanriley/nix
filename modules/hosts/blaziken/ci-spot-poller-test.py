from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

import ci_spot_poller as poller_mod

SYSTEM = "/nix/store/" + "a" * 32 + "-nixos-system-ci-builder-26.05"
PROJECT = "my-ci-project"


def make_key_file(tmp_path: Path) -> Path:
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    ).decode("ascii")
    path = tmp_path / "gcp-key.json"
    path.write_text(
        json.dumps(
            {
                "project_id": PROJECT,
                "client_email": f"ci@{PROJECT}.iam.gserviceaccount.com",
                "token_uri": poller_mod.TOKEN_URI,
                "private_key": pem,
            }
        )
    )
    return path


def make_config(
    tmp_path: Path,
    *,
    system: str = SYSTEM,
    with_cache: bool = False,
    max_instances: int = 4,
    zones: str = "us-central1-a,us-central1-b",
) -> poller_mod.Config:
    token = tmp_path / "bk-token"
    token.write_text("secret-bk-token\n")
    sys_file = tmp_path / "ci-builder-system"
    sys_file.write_text(system + "\n")
    startup = tmp_path / "startup.sh"
    startup.write_text("#!/bin/sh\necho hi\n")
    env = {
        "BUILDKITE_AGENT_TOKEN_PATH": str(token),
        "GCP_KEY_PATH": str(make_key_file(tmp_path)),
        "CI_BUILDER_SYSTEM_FILE": str(sys_file),
        "CI_BUILDER_STARTUP_SCRIPT": str(startup),
        "CI_SPOT_MAX_INSTANCES": str(max_instances),
        "CI_SPOT_ZONES": zones,
    }
    if with_cache:
        creds = tmp_path / "cache-creds"
        creds.write_text("hmac-creds")
        skey = tmp_path / "cache-key"
        skey.write_text("signing-key")
        env["CI_CACHE_CREDENTIALS_PATH"] = str(creds)
        env["CI_CACHE_SIGNING_KEY_PATH"] = str(skey)
    return poller_mod.config_from_env(env)


def iso(ts: float) -> str:
    return datetime.fromtimestamp(ts, tz=timezone.utc).isoformat()


class FakeApi:
    def __init__(
        self,
        scheduled: int = 0,
        idle: int = 0,
        instances: dict[str, list[dict[str, Any]]] | None = None,
        ready: set[str] | None = None,
        fail_zones: set[str] | None = None,
    ) -> None:
        self.scheduled = scheduled
        self.idle = idle
        self.instances = instances or {}
        self.ready = ready or set()
        self.fail_zones = fail_zones or set()
        self.token_calls = 0
        self.launched: list[tuple[str, dict[str, Any]]] = []
        self.deleted: list[str] = []

    def __call__(
        self,
        method: str,
        url: str,
        headers: dict[str, str],
        body: bytes | None,
        timeout: float,
    ) -> tuple[int, bytes]:
        if url == poller_mod.METRICS_URL:
            data = {
                "jobs": {"queues": {"spot-builders": {"scheduled": self.scheduled}}},
                "agents": {"queues": {"spot-builders": {"idle": self.idle}}},
            }
            return 200, json.dumps(data).encode()
        if url == poller_mod.TOKEN_URI:
            self.token_calls += 1
            return 200, json.dumps({"access_token": "tok", "expires_in": 3600}).encode()
        if "/aggregated/instances" in url:
            items = {f"zones/{z}": {"instances": v} for z, v in self.instances.items()}
            return 200, json.dumps({"items": items}).encode()
        if "/getGuestAttributes" in url:
            name = url.split("/instances/")[1].split("/")[0]
            if name not in self.ready:
                return 404, b""
            payload = {
                "queryValue": {
                    "items": [{"namespace": "ci-builder", "key": "ready", "value": "1"}]
                }
            }
            return 200, json.dumps(payload).encode()
        if method == "DELETE":
            name = url.rsplit("/", 1)[1]
            self.deleted.append(name)
            return 200, b"{}"
        if method == "POST" and url.endswith("/instances"):
            zone = url.split("/zones/")[1].split("/")[0]
            if zone in self.fail_zones:
                return 503, json.dumps({"error": {"message": "stockout"}}).encode()
            self.launched.append((zone, json.loads(body or b"{}")))
            return 200, b"{}"
        raise AssertionError(f"unexpected request: {method} {url}")


def test_config_validation(tmp_path: Path) -> None:
    with pytest.raises(ValueError):
        poller_mod.config_from_env({})
    cfg = make_config(tmp_path, max_instances=2)
    assert cfg.queue == "spot-builders"
    assert cfg.max_instances == 2
    assert cfg.machine_type == poller_mod.DEFAULT_MACHINE_TYPE


def test_read_system_validation(tmp_path: Path) -> None:
    good = tmp_path / "good"
    good.write_text(SYSTEM + "\n")
    assert poller_mod.read_system(good) == SYSTEM

    bad = tmp_path / "bad"
    bad.write_text("/nix/store/short-nixos-system-ci-builder\n")
    assert poller_mod.read_system(bad) is None


def test_launches_with_cache_and_reuses_token(tmp_path: Path) -> None:
    now = 1_700_000_000.0
    cfg = make_config(tmp_path, with_cache=True, max_instances=4)
    api = FakeApi(scheduled=2, idle=0)
    p = poller_mod.Poller(cfg, http_request=api, now=lambda: now)

    p.cycle()
    p.cycle()

    assert len(api.launched) == 4
    assert api.token_calls == 1
    meta = {
        item["key"]: item["value"] for item in api.launched[0][1]["metadata"]["items"]
    }
    assert meta["ci-builder-system"] == SYSTEM
    assert meta["ci-cache-credentials"] == "hmac-creds"
    assert meta["ci-cache-signing-key"] == "signing-key"
    assert api.launched[0][1]["scheduling"]["provisioningModel"] == "SPOT"


def test_respects_idle_pending_and_max_instances(tmp_path: Path) -> None:
    now = 1_700_000_000.0
    cfg = make_config(tmp_path, max_instances=3)
    instances = {
        "us-central1-a": [
            {"name": "vm-ready", "status": "RUNNING", "creationTimestamp": iso(now - 60)},
            {"name": "vm-boot", "status": "RUNNING", "creationTimestamp": iso(now - 60)},
        ]
    }
    api = FakeApi(scheduled=5, idle=1, instances=instances, ready={"vm-ready"})
    poller_mod.Poller(cfg, http_request=api, now=lambda: now).cycle()

    # wanted = 5 - 1 - 1 = 3, room = 3 - 2 = 1
    assert len(api.launched) == 1


def test_rotates_zones_on_insert_failure(tmp_path: Path) -> None:
    now = 1_700_000_000.0
    cfg = make_config(tmp_path, zones="us-central1-a,us-central1-b")
    api = FakeApi(scheduled=1, fail_zones={"us-central1-a"})
    poller_mod.Poller(cfg, http_request=api, now=lambda: now).cycle()

    assert [zone for zone, _ in api.launched] == ["us-central1-b"]


def test_reaps_dead_old_and_stuck_instances(tmp_path: Path) -> None:
    now = 1_700_000_000.0
    cfg = make_config(tmp_path)
    instances = {
        "us-central1-a": [
            {"name": "dead", "status": "TERMINATED", "creationTimestamp": iso(now - 10)},
            {
                "name": "too-old",
                "status": "RUNNING",
                "creationTimestamp": iso(now - poller_mod.MAX_AGE - 1),
            },
            {
                "name": "stuck",
                "status": "RUNNING",
                "creationTimestamp": iso(now - poller_mod.NOT_READY_GRACE - 1),
            },
            {
                "name": "young",
                "status": "RUNNING",
                "creationTimestamp": iso(now - 60),
            },
            {
                "name": "healthy",
                "status": "RUNNING",
                "creationTimestamp": iso(now - 3600),
            },
        ]
    }
    api = FakeApi(
        scheduled=0,
        instances=instances,
        ready={"too-old", "healthy"},
    )
    poller_mod.Poller(cfg, http_request=api, now=lambda: now).cycle()

    assert api.deleted == ["dead", "too-old", "stuck"]
