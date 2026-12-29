"""Launch and reap GCE Spot VMs for the Buildkite spot-builders queue."""

from __future__ import annotations

import base64
import json
import os
import re
import secrets
import sys
import time
import traceback
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable, Mapping
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa

METRICS_URL = "https://agent.buildkite.com/v3/metrics"
TOKEN_URI = "https://oauth2.googleapis.com/token"
COMPUTE = "https://compute.googleapis.com/compute/v1"
SCOPE = "https://www.googleapis.com/auth/compute"
GRANT_TYPE = "urn:ietf:params:oauth:grant-type:jwt-bearer"

REGION = "us-central1"
SUBNETWORK = "maybe-ci-us-central1"
IMAGE_FAMILY = "ci-builder"
LABEL = "maybe-ci"
LABEL_FILTER = 'labels.maybe-ci = "true"'
DEFAULT_ZONES = "us-central1-a,us-central1-b,us-central1-c,us-central1-f"
DEFAULT_MACHINE_TYPE = "c4d-highcpu-16"
DEAD = frozenset(
    {"TERMINATED", "STOPPED", "SUSPENDED", "STOPPING", "SUSPENDING"}
)

SYSTEM_PATTERN = re.compile(
    r"/nix/store/[0-9a-df-np-sv-z]{32}-nixos-system-[0-9A-Za-z+._?=-]+"
)
INSTANCE_METADATA = {
    "enable-guest-attributes": "TRUE",
    "block-project-ssh-keys": "TRUE",
    "enable-oslogin": "FALSE",
    "serial-port-enable": "FALSE",
}

INTERVAL = 30.0
REQUEST_TIMEOUT = 30.0
NOT_READY_GRACE = 15 * 60
MAX_AGE = 6 * 3600 + 15 * 60
RUN_DURATION = 6 * 3600
TOKEN_MARGIN = 300
MAX_PAGES = 20

HttpRequest = Callable[
    [str, str, Mapping[str, str], bytes | None, float], tuple[int, bytes]
]


def log(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def urllib_request(
    method: str,
    url: str,
    headers: Mapping[str, str],
    body: bytes | None,
    timeout: float,
) -> tuple[int, bytes]:
    req = urllib.request.Request(
        url, data=body, headers=dict(headers), method=method
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as err:
        return err.code, err.read()


@dataclass(frozen=True)
class Config:
    agent_token_path: Path
    gcp_key_path: Path
    system_file: Path
    startup_script: str
    cache_credentials_path: Path | None
    cache_signing_key_path: Path | None
    queue: str
    max_instances: int
    zones: tuple[str, ...]
    machine_type: str


def config_from_env(env: Mapping[str, str]) -> Config:
    def required(name: str) -> str:
        val = env.get(name, "").strip()
        if not val:
            raise ValueError(f"missing required environment variable: {name}")
        return val

    def optional_path(name: str) -> Path | None:
        val = env.get(name, "").strip()
        return Path(val) if val else None

    startup_path = Path(required("CI_BUILDER_STARTUP_SCRIPT"))
    zones = tuple(
        z.strip()
        for z in env.get("CI_SPOT_ZONES", DEFAULT_ZONES).split(",")
        if z.strip()
    )
    if not zones:
        raise ValueError("CI_SPOT_ZONES must contain at least one zone")

    max_instances = int(env.get("CI_SPOT_MAX_INSTANCES", "4"))
    if max_instances < 1:
        raise ValueError("CI_SPOT_MAX_INSTANCES must be >= 1")

    return Config(
        agent_token_path=Path(required("BUILDKITE_AGENT_TOKEN_PATH")),
        gcp_key_path=Path(required("GCP_KEY_PATH")),
        system_file=Path(required("CI_BUILDER_SYSTEM_FILE")),
        startup_script=startup_path.read_text(),
        cache_credentials_path=optional_path("CI_CACHE_CREDENTIALS_PATH"),
        cache_signing_key_path=optional_path("CI_CACHE_SIGNING_KEY_PATH"),
        queue=(
            env.get("CI_SPOT_QUEUE", "spot-builders").strip()
            or "spot-builders"
        ),
        max_instances=max_instances,
        zones=zones,
        machine_type=(
            env.get("CI_SPOT_MACHINE_TYPE", DEFAULT_MACHINE_TYPE).strip()
            or DEFAULT_MACHINE_TYPE
        ),
    )


@dataclass(frozen=True)
class ServiceAccount:
    project: str
    email: str
    token_uri: str
    private_key: rsa.RSAPrivateKey


def load_service_account(path: Path) -> ServiceAccount:
    data = json.loads(path.read_text())
    key = serialization.load_pem_private_key(
        data["private_key"].encode("utf-8"), password=None
    )
    if not isinstance(key, rsa.RSAPrivateKey):
        raise ValueError("GCP service account key must be RSA")
    return ServiceAccount(
        project=data["project_id"],
        email=data["client_email"],
        token_uri=data.get("token_uri", TOKEN_URI),
        private_key=key,
    )


def sign_assertion(account: ServiceAccount, issued: int) -> str:
    header = b64url(json.dumps({"alg": "RS256", "typ": "JWT"}).encode("utf-8"))
    claims = b64url(
        json.dumps(
            {
                "iss": account.email,
                "scope": SCOPE,
                "aud": account.token_uri,
                "iat": issued,
                "exp": issued + 3600,
            }
        ).encode("utf-8")
    )
    signing_input = f"{header}.{claims}".encode("ascii")
    sig = account.private_key.sign(
        signing_input, padding.PKCS1v15(), hashes.SHA256()
    )
    return f"{header}.{claims}.{b64url(sig)}"


def read_system(path: Path) -> str | None:
    try:
        system = path.read_text().strip()
    except OSError as err:
        log(f"cannot read ci-builder system file {path}: {err}")
        return None
    if not SYSTEM_PATTERN.fullmatch(system):
        log(f"invalid ci-builder system path in {path}: {system!r}")
        return None
    return system


def parse_metrics(body: bytes, queue: str) -> tuple[int, int]:
    data = json.loads(body)
    job_q = data.get("jobs", {}).get("queues", {}).get(queue, {})
    agent_q = data.get("agents", {}).get("queues", {}).get(queue, {})
    return int(job_q.get("scheduled", 0)), int(agent_q.get("idle", 0))


def instance_body(
    project: str,
    name: str,
    machine_type: str,
    zone: str,
    metadata: Mapping[str, str],
) -> dict[str, object]:
    return {
        "name": name,
        "machineType": f"zones/{zone}/machineTypes/{machine_type}",
        "labels": {LABEL: "true"},
        "disks": [
            {
                "boot": True,
                "autoDelete": True,
                "initializeParams": {
                    "sourceImage": (
                        f"projects/{project}/global/images/family/"
                        f"{IMAGE_FAMILY}"
                    ),
                    "diskType": f"zones/{zone}/diskTypes/hyperdisk-balanced",
                    "diskSizeGb": "60",
                    "provisionedIops": "3000",
                    "provisionedThroughput": "140",
                },
            }
        ],
        "networkInterfaces": [
            {
                "subnetwork": (
                    f"projects/{project}/regions/{REGION}"
                    f"/subnetworks/{SUBNETWORK}"
                ),
                "nicType": "GVNIC",
                "accessConfigs": [
                    {"type": "ONE_TO_ONE_NAT", "name": "External NAT"}
                ],
            }
        ],
        "scheduling": {
            "provisioningModel": "SPOT",
            "instanceTerminationAction": "DELETE",
            "maxRunDuration": {"seconds": str(RUN_DURATION)},
            "automaticRestart": False,
            "onHostMaintenance": "TERMINATE",
        },
        "metadata": {
            "items": [{"key": k, "value": v} for k, v in metadata.items()]
        },
    }


def error_message(body: bytes) -> str:
    try:
        data = json.loads(body)
        err = data.get("error", {})
        if isinstance(err, dict) and "message" in err:
            return str(err["message"])
    except (ValueError, UnicodeDecodeError):
        pass
    return body.decode("utf-8", errors="replace").strip()[:400]


class Poller:
    def __init__(
        self,
        config: Config,
        http_request: HttpRequest = urllib_request,
        now: Callable[[], float] = time.time,
    ) -> None:
        self._config = config
        self._http = http_request
        self._now = now
        self._token: tuple[str, float] | None = None

    def _access_token(self, account: ServiceAccount) -> str:
        now = self._now()
        if self._token is not None and now < self._token[1] - TOKEN_MARGIN:
            return self._token[0]
        assertion = sign_assertion(account, int(now))
        payload = urllib.parse.urlencode(
            {"grant_type": GRANT_TYPE, "assertion": assertion}
        ).encode("utf-8")
        status, body = self._http(
            "POST",
            account.token_uri,
            {"Content-Type": "application/x-www-form-urlencoded"},
            payload,
            REQUEST_TIMEOUT,
        )
        if status != 200:
            raise RuntimeError(
                f"OAuth token HTTP {status}: {error_message(body)}"
            )
        data = json.loads(body)
        token = data["access_token"]
        expires_in = float(data.get("expires_in", 3600))
        self._token = (token, now + expires_in)
        return token

    def _gcp_request(
        self,
        account: ServiceAccount,
        method: str,
        url: str,
        body: dict[str, object] | None = None,
    ) -> tuple[int, bytes]:
        token = self._access_token(account)
        headers = {"Authorization": f"Bearer {token}"}
        raw: bytes | None = None
        if body is not None:
            headers["Content-Type"] = "application/json"
            raw = json.dumps(body).encode("utf-8")
        return self._http(method, url, headers, raw, REQUEST_TIMEOUT)

    def _list_instances(
        self, account: ServiceAccount
    ) -> list[tuple[str, dict]]:
        instances: list[tuple[str, dict]] = []
        page_token: str | None = None
        for _ in range(MAX_PAGES):
            params = {"filter": LABEL_FILTER}
            if page_token:
                params["pageToken"] = page_token
            url = (
                f"{COMPUTE}/projects/{account.project}/aggregated/instances?"
                + urllib.parse.urlencode(params)
            )
            status, body = self._gcp_request(account, "GET", url)
            if status != 200:
                raise RuntimeError(
                    f"listing instances HTTP {status}: {error_message(body)}"
                )
            data = json.loads(body)
            for scope, entry in data.get("items", {}).items():
                zone = scope.removeprefix("zones/")
                for inst in entry.get("instances", []):
                    instances.append((zone, inst))
            page_token = data.get("nextPageToken")
            if not page_token:
                break
        return instances

    def _is_ready(self, account: ServiceAccount, zone: str, name: str) -> bool:
        url = (
            f"{COMPUTE}/projects/{account.project}/zones/{zone}"
            f"/instances/{name}/getGuestAttributes?"
            + urllib.parse.urlencode({"queryPath": "ci-builder/"})
        )
        status, body = self._gcp_request(account, "GET", url)
        if status == 404:
            return False
        if status != 200:
            log(
                f"guest attributes for {name} HTTP {status}: "
                f"{error_message(body)}"
            )
            return False
        data = json.loads(body)
        items = data.get("queryValue", {}).get("items", [])
        return any(
            item.get("namespace") == "ci-builder"
            and item.get("key") == "ready"
            and item.get("value") == "1"
            for item in items
        )

    def _delete_instance(
        self, account: ServiceAccount, zone: str, name: str, reason: str
    ) -> None:
        url = (
            f"{COMPUTE}/projects/{account.project}/zones/{zone}"
            f"/instances/{name}"
        )
        log(f"deleting {name} in {zone}: {reason}")
        status, body = self._gcp_request(account, "DELETE", url)
        if status not in (200, 204, 404):
            log(f"deleting {name} failed HTTP {status}: {error_message(body)}")

    def _cache_metadata(self) -> dict[str, str]:
        creds_path = self._config.cache_credentials_path
        key_path = self._config.cache_signing_key_path
        if creds_path is None or key_path is None:
            return {}
        try:
            return {
                "ci-cache-credentials": creds_path.read_text(),
                "ci-cache-signing-key": key_path.read_text(),
            }
        except OSError as err:
            log(f"cache metadata unavailable, launching without cache: {err}")
            return {}

    def _launch(
        self,
        account: ServiceAccount,
        agent_token: str,
        system: str,
        count: int,
    ) -> None:
        metadata = {
            "startup-script": self._config.startup_script,
            "buildkite-agent-token": agent_token,
            "ci-builder-system": system,
            **self._cache_metadata(),
            **INSTANCE_METADATA,
        }
        failed_zones: set[str] = set()
        for _ in range(count):
            for zone in self._config.zones:
                if zone in failed_zones:
                    continue
                name = f"ci-builder-{secrets.token_hex(4)}"
                url = (
                    f"{COMPUTE}/projects/{account.project}/zones/{zone}"
                    "/instances"
                )
                body = instance_body(
                    account.project,
                    name,
                    self._config.machine_type,
                    zone,
                    metadata,
                )
                status, resp = self._gcp_request(account, "POST", url, body)
                if status in (200, 201):
                    log(
                        f"launched {name} ({self._config.machine_type}) "
                        f"in {zone}"
                    )
                    break
                log(
                    f"launch failed in {zone} HTTP {status}: "
                    f"{error_message(resp)}"
                )
                failed_zones.add(zone)
            else:
                log("all configured zones failed this cycle")
                return

    def cycle(self) -> None:
        agent_token = self._config.agent_token_path.read_text().strip()
        if not agent_token:
            log("Buildkite agent token is empty")
            return

        status, body = self._http(
            "GET",
            METRICS_URL,
            {"Authorization": f"Token {agent_token}"},
            None,
            REQUEST_TIMEOUT,
        )
        if status != 200:
            log(f"Buildkite metrics HTTP {status}: {error_message(body)}")
            return
        scheduled, idle = parse_metrics(body, self._config.queue)

        account = load_service_account(self._config.gcp_key_path)
        instances = self._list_instances(account)

        now = self._now()
        live = 0
        pending = 0
        for zone, inst in instances:
            name = inst["name"]
            state = inst.get("status", "")
            created = datetime.fromisoformat(
                inst["creationTimestamp"]
            ).timestamp()
            age = now - created
            if state in DEAD:
                self._delete_instance(account, zone, name, f"status {state}")
                continue
            if age > MAX_AGE:
                self._delete_instance(account, zone, name, "exceeded max age")
                continue
            ready = self._is_ready(account, zone, name)
            if not ready and age > NOT_READY_GRACE:
                self._delete_instance(
                    account, zone, name, "not ready after 15m"
                )
                continue
            live += 1
            if not ready:
                pending += 1

        wanted = max(0, scheduled - idle - pending)
        count = min(wanted, max(0, self._config.max_instances - live))
        if count == 0:
            return

        system = read_system(self._config.system_file)
        if system is None:
            return

        log(
            f"{scheduled} scheduled, {idle} idle, {pending} pending, "
            f"{live} live; launching {count}"
        )
        self._launch(account, agent_token, system, count)

    def run(self) -> None:
        while True:
            started = time.monotonic()
            try:
                self.cycle()
            except Exception:
                log("cycle failed:\n" + traceback.format_exc())
            time.sleep(max(0.0, INTERVAL - (time.monotonic() - started)))


def main() -> None:
    Poller(config_from_env(os.environ)).run()


if __name__ == "__main__":
    main()
