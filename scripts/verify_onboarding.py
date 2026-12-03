#!/usr/bin/env python3
"""Customer onboarding readiness checker.

Validates a customer's onboarding configuration (auth, webhook, region,
environment drift) and runs connectivity probes, then prints a pass/fail
readiness report. Designed for TAM / Solutions Engineering onboarding calls
and for CI/cron use.

All customers, endpoints and metrics in the bundled configs are SIMULATED
DEMO DATA. The default mode ("simulated") never opens a network connection.

Exit codes:
    0  READY       - no critical check failed
    1  NOT READY   - at least one critical check failed
    2  CONFIG ERROR - the config file could not be loaded or is incomplete

Usage:
    python scripts/verify_onboarding.py --config config/demo-onboarding.json
    python scripts/verify_onboarding.py --config config/demo-onboarding.json \
        --json-out reports/readiness.json --md-out reports/readiness.md
    python scripts/verify_onboarding.py --config my.json --mode live
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request
from collections.abc import Callable, Mapping
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import NamedTuple

PASS = "PASS"
WARN = "WARN"
FAIL = "FAIL"

EXIT_READY = 0
EXIT_NOT_READY = 1
EXIT_CONFIG_ERROR = 2

REQUIRED_KEYS = (
    "customer",
    "environment",
    "api_base_url",
    "region",
    "allowed_regions",
    "auth",
    "webhook",
    "expected",
    "observed",
)

DEFAULT_THRESHOLDS = {
    "max_latency_ms": 800,
    "token_expiry_warning_days": 7,
    "max_webhook_timeout_seconds": 10,
}


class ConfigError(Exception):
    """Raised when the onboarding config cannot be used."""


@dataclass
class CheckResult:
    check_id: str
    name: str
    status: str
    critical: bool
    detail: str
    remediation: str = ""


class ProbeResult(NamedTuple):
    status_code: int | None
    latency_ms: float | None
    error: str | None


Prober = Callable[[str], ProbeResult]


# --------------------------------------------------------------------------- #
# Config loading
# --------------------------------------------------------------------------- #
def load_config(path: str | Path) -> dict:
    """Load and minimally validate an onboarding config file."""
    try:
        data = json.loads(Path(path).read_text(encoding="utf-8"))
    except FileNotFoundError as exc:
        raise ConfigError(f"config file not found: {path}") from exc
    except json.JSONDecodeError as exc:
        raise ConfigError(f"invalid JSON in {path}: {exc}") from exc
    if not isinstance(data, dict):
        raise ConfigError("config must be a JSON object at the top level")
    missing = [key for key in REQUIRED_KEYS if key not in data]
    if missing:
        raise ConfigError("missing required keys: " + ", ".join(missing))
    return data


def thresholds(config: Mapping) -> dict:
    merged = dict(DEFAULT_THRESHOLDS)
    merged.update(config.get("thresholds", {}))
    return merged


def parse_iso(value: str) -> datetime:
    """Parse an ISO-8601 timestamp; a trailing 'Z' is treated as UTC."""
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed


def resolve_secret(env_var: str | None, demo_value: str | None, env: Mapping[str, str],
                   mode: str) -> str | None:
    """Return a secret from the environment; fall back to demo value in simulated mode only."""
    if env_var and env.get(env_var):
        return env[env_var]
    if mode == "simulated" and demo_value:
        return demo_value
    return None


# --------------------------------------------------------------------------- #
# Individual checks (pure functions -> easy to unit test)
# --------------------------------------------------------------------------- #
def check_api_base_url(config: Mapping) -> CheckResult:
    url = str(config.get("api_base_url", "")).strip()
    if url.startswith("https://") and len(url) > len("https://"):
        return CheckResult("CFG-001", "API base URL uses HTTPS", PASS, True, url)
    return CheckResult(
        "CFG-001", "API base URL uses HTTPS", FAIL, True,
        f"api_base_url is '{url or '<empty>'}'",
        "Set api_base_url to the HTTPS endpoint from the welcome pack; plain HTTP is rejected.",
    )


def check_region(config: Mapping) -> CheckResult:
    region = config.get("region")
    allowed = config.get("allowed_regions", [])
    if region in allowed:
        return CheckResult("CFG-002", "Region matches data-residency policy", PASS, True,
                           f"{region} is in allowed regions {allowed}")
    return CheckResult(
        "CFG-002", "Region matches data-residency policy", FAIL, True,
        f"{region} is not in allowed regions {allowed}",
        "Point the client at an EU region from the contract (e.g. eu-central-1) "
        "and confirm with the customer's DPO before go-live.",
    )


def check_credentials_present(config: Mapping, env: Mapping[str, str], mode: str) -> CheckResult:
    auth = config.get("auth", {})
    client_id = auth.get("client_id")
    token = resolve_secret(auth.get("token_env"), auth.get("demo_token"), env, mode)
    missing = []
    if not client_id:
        missing.append("auth.client_id")
    if not token:
        missing.append(f"API token (env var {auth.get('token_env', '<unset>')})")
    if not missing:
        return CheckResult("AUTH-001", "API credentials present", PASS, True,
                           f"client_id={client_id}, token resolved (value not shown)")
    return CheckResult(
        "AUTH-001", "API credentials present", FAIL, True,
        "missing: " + ", ".join(missing),
        "Export the token in the shell or CI secret store; never commit it to the config file.",
    )


def check_token_expiry(config: Mapping, now: datetime, warning_days: int) -> CheckResult:
    raw = config.get("auth", {}).get("token_expires_at")
    if not raw:
        return CheckResult("AUTH-002", "Token expiry", WARN, False,
                           "token_expires_at not provided",
                           "Record the token expiry so rotation can be scheduled.")
    try:
        expires = parse_iso(raw)
    except ValueError:
        return CheckResult("AUTH-002", "Token expiry", FAIL, True,
                           f"unparseable token_expires_at '{raw}'",
                           "Use ISO-8601, e.g. 2027-01-31T00:00:00Z.")
    remaining = expires - now
    if remaining <= timedelta(0):
        return CheckResult(
            "AUTH-002", "Token expiry", FAIL, True,
            f"token expired at {expires.isoformat()}",
            "Rotate the token in the customer console and update the secret store.",
        )
    if remaining < timedelta(days=warning_days):
        return CheckResult(
            "AUTH-002", "Token expiry", WARN, False,
            f"token expires in {remaining.days} day(s)",
            "Schedule rotation with the customer before expiry.",
        )
    return CheckResult("AUTH-002", "Token expiry", PASS, True,
                       f"valid for {remaining.days} more day(s)")


def check_scopes(config: Mapping) -> CheckResult:
    auth = config.get("auth", {})
    required = set(auth.get("required_scopes", []))
    granted = set(auth.get("granted_scopes", []))
    missing = sorted(required - granted)
    if not missing:
        return CheckResult("AUTH-003", "Required OAuth scopes granted", PASS, True,
                           f"{len(required)} required scope(s) granted")
    return CheckResult(
        "AUTH-003", "Required OAuth scopes granted", FAIL, True,
        "missing scopes: " + ", ".join(missing),
        "Ask the customer admin to re-consent the app with the missing scopes.",
    )


def check_webhook_url(config: Mapping) -> CheckResult:
    url = str(config.get("webhook", {}).get("url", "")).strip()
    if url.startswith("https://"):
        return CheckResult("HOOK-001", "Webhook endpoint uses HTTPS", PASS, True, url)
    return CheckResult(
        "HOOK-001", "Webhook endpoint uses HTTPS", FAIL, True,
        f"webhook.url is '{url or '<empty>'}'",
        "Webhooks are only delivered to HTTPS endpoints with a valid public certificate.",
    )


def check_webhook_resilience(config: Mapping, max_timeout: int) -> CheckResult:
    hook = config.get("webhook", {})
    timeout = hook.get("timeout_seconds")
    retries = hook.get("max_retries", 0)
    problems = []
    if not isinstance(timeout, (int, float)) or timeout <= 0:
        problems.append("timeout_seconds not set")
    elif timeout > max_timeout:
        problems.append(f"timeout_seconds={timeout} exceeds {max_timeout}s platform limit")
    if not isinstance(retries, int) or retries < 1:
        problems.append("max_retries must be >= 1")
    if not problems:
        return CheckResult("HOOK-002", "Webhook timeout & retry policy", PASS, False,
                           f"timeout={timeout}s, retries={retries}")
    return CheckResult(
        "HOOK-002", "Webhook timeout & retry policy", WARN, False,
        "; ".join(problems),
        "Acknowledge webhooks fast (return 2xx, process async) and enable retries.",
    )


def check_webhook_signing(config: Mapping, env: Mapping[str, str], mode: str) -> CheckResult:
    hook = config.get("webhook", {})
    secret = resolve_secret(hook.get("signing_secret_env"), hook.get("demo_signing_secret"),
                            env, mode)
    if secret:
        return CheckResult("HOOK-003", "Webhook signing secret configured", PASS, True,
                           "signing secret resolved (value not shown)")
    return CheckResult(
        "HOOK-003", "Webhook signing secret configured", FAIL, True,
        f"env var {hook.get('signing_secret_env', '<unset>')} is empty",
        "Without signature verification the receiver cannot trust webhook payloads.",
    )


def check_environment_drift(config: Mapping) -> CheckResult:
    expected = config.get("expected", {})
    observed = config.get("observed", {})
    critical_keys = set(config.get("drift_policy", {}).get("critical_keys", ["api_version"]))
    drifted = {
        key: (value, observed.get(key))
        for key, value in expected.items()
        if observed.get(key) != value
    }
    if not drifted:
        return CheckResult("DRIFT-001", "Environment drift (expected vs observed)", PASS, True,
                           f"{len(expected)} setting(s) match")
    is_critical = bool(critical_keys & drifted.keys())
    detail = "; ".join(f"{k}: expected={e} observed={o}" for k, (e, o) in sorted(drifted.items()))
    return CheckResult(
        "DRIFT-001", "Environment drift (expected vs observed)",
        FAIL if is_critical else WARN, is_critical, detail,
        "Align the customer environment with the onboarding baseline "
        "(see runbooks/troubleshooting-and-escalation.md, section 3).",
    )


def check_probe(check_id: str, name: str, path: str, prober: Prober,
                max_latency_ms: float) -> CheckResult:
    result = prober(path)
    if result.error or result.status_code is None:
        return CheckResult(check_id, name, FAIL, True,
                           f"GET {path} failed: {result.error or 'no response'}",
                           "Check DNS, firewall/proxy egress rules and TLS inspection.")
    if result.status_code in (401, 403):
        return CheckResult(check_id, name, FAIL, True,
                           f"GET {path} -> HTTP {result.status_code}",
                           "Auth rejected: verify token, scopes and clock skew "
                           "(runbook section 1).")
    if result.status_code >= 400:
        return CheckResult(check_id, name, FAIL, True,
                           f"GET {path} -> HTTP {result.status_code}",
                           "Unexpected error status: capture the request ID and escalate if 5xx.")
    latency = result.latency_ms or 0.0
    if latency > max_latency_ms:
        return CheckResult(check_id, name, WARN, False,
                           f"GET {path} -> HTTP {result.status_code} in {latency:.0f} ms "
                           f"(threshold {max_latency_ms:.0f} ms)",
                           "Check client network path / region; see runbook section 2.")
    return CheckResult(check_id, name, PASS, True,
                       f"GET {path} -> HTTP {result.status_code} in {latency:.0f} ms")


# --------------------------------------------------------------------------- #
# Probers
# --------------------------------------------------------------------------- #
def simulated_prober(config: Mapping) -> Prober:
    """Return a prober that answers from config['simulated_probes'] without any network I/O."""
    probes = config.get("simulated_probes", {})

    def probe(path: str) -> ProbeResult:
        entry = probes.get(path)
        if entry is None:
            return ProbeResult(None, None, f"no simulated probe defined for {path}")
        return ProbeResult(entry.get("status_code"), entry.get("latency_ms"), entry.get("error"))

    return probe


def http_prober(base_url: str, token: str | None, timeout: float = 5.0) -> Prober:
    """Return a prober that performs real HTTPS GET requests (live mode)."""

    def probe(path: str) -> ProbeResult:
        request = urllib.request.Request(base_url.rstrip("/") + path, method="GET")
        request.add_header("User-Agent", "onboarding-readiness-check/1.0")
        if token:
            request.add_header("Authorization", f"Bearer {token}")
        start = time.perf_counter()
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:  # noqa: S310
                status = response.status
        except urllib.error.HTTPError as exc:
            status = exc.code
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            return ProbeResult(None, None, str(getattr(exc, "reason", exc)))
        return ProbeResult(status, (time.perf_counter() - start) * 1000, None)

    return probe


# --------------------------------------------------------------------------- #
# Orchestration & reporting
# --------------------------------------------------------------------------- #
def run_checks(config: Mapping, *, mode: str = "simulated", env: Mapping[str, str] | None = None,
               now: datetime | None = None, prober: Prober | None = None) -> list[CheckResult]:
    env = os.environ if env is None else env
    now = now or datetime.now(timezone.utc)
    limits = thresholds(config)
    if prober is None:
        if mode == "live":
            token = resolve_secret(config["auth"].get("token_env"), None, env, mode)
            prober = http_prober(config["api_base_url"], token)
        else:
            prober = simulated_prober(config)
    paths = config.get("probe_paths", {"health": "/v1/health", "smoke": "/v1/account"})
    return [
        check_api_base_url(config),
        check_region(config),
        check_credentials_present(config, env, mode),
        check_token_expiry(config, now, limits["token_expiry_warning_days"]),
        check_scopes(config),
        check_webhook_url(config),
        check_webhook_resilience(config, limits["max_webhook_timeout_seconds"]),
        check_webhook_signing(config, env, mode),
        check_environment_drift(config),
        check_probe("CONN-001", "Health endpoint reachable", paths["health"], prober,
                    limits["max_latency_ms"]),
        check_probe("CONN-002", "Authenticated smoke call", paths["smoke"], prober,
                    limits["max_latency_ms"]),
    ]


def build_report(config: Mapping, results: list[CheckResult], *, mode: str,
                 now: datetime | None = None) -> dict:
    now = now or datetime.now(timezone.utc)
    counts = {status: sum(r.status == status for r in results) for status in (PASS, WARN, FAIL)}
    blocking = [r.check_id for r in results if r.status == FAIL and r.critical]
    return {
        "report_type": "onboarding_readiness",
        "data_notice": "SIMULATED DEMO DATA" if config.get("demo", True) else "customer data",
        "customer": config["customer"],
        "environment": config["environment"],
        "mode": mode,
        "generated_at": now.isoformat(timespec="seconds"),
        "ready": not blocking,
        "summary": {**counts, "total": len(results), "blocking_checks": blocking},
        "checks": [asdict(r) for r in results],
    }


def render_markdown(report: dict) -> str:
    verdict = "READY" if report["ready"] else "NOT READY"
    s = report["summary"]
    lines = [
        f"# Onboarding Readiness Report - {report['customer']}",
        "",
        f"> {report['data_notice']}. Environment: `{report['environment']}`, "
        f"mode: `{report['mode']}`, generated: {report['generated_at']}",
        "",
        f"**Verdict: {verdict}** - {s[PASS]} pass, {s[WARN]} warn, {s[FAIL]} fail "
        f"({s['total']} checks)",
        "",
        "| ID | Check | Status | Critical | Detail |",
        "| --- | --- | --- | --- | --- |",
    ]
    for c in report["checks"]:
        detail = c["detail"].replace("|", "\\|")
        lines.append(f"| {c['check_id']} | {c['name']} | {c['status']} | "
                     f"{'yes' if c['critical'] else 'no'} | {detail} |")
    actions = [c for c in report["checks"] if c["status"] != PASS]
    lines += ["", "## Next actions", ""]
    if actions:
        for c in actions:
            lines.append(f"- **{c['check_id']}** ({c['status']}): {c['remediation']}")
    else:
        lines.append("- None. Proceed to go-live sign-off.")
    return "\n".join(lines) + "\n"


def render_terminal(report: dict) -> str:
    out = [
        f"Onboarding readiness: {report['customer']} [{report['environment']}] "
        f"({report['data_notice']})",
        "-" * 78,
    ]
    for c in report["checks"]:
        out.append(f"[{c['status']}] {c['check_id']:<9} {c['name']:<42} {c['detail']}")
    s = report["summary"]
    out.append("-" * 78)
    verdict = "READY" if report["ready"] else "NOT READY"
    out.append(f"RESULT: {verdict}  ({s[PASS]} pass / {s[WARN]} warn / {s[FAIL]} fail)")
    if s["blocking_checks"]:
        out.append("Blocking: " + ", ".join(s["blocking_checks"]))
    return "\n".join(out)


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Customer onboarding readiness checker.")
    parser.add_argument("--config", required=True, help="Path to onboarding config JSON")
    parser.add_argument("--mode", choices=("simulated", "live"), default="simulated",
                        help="simulated (no network, default) or live HTTPS probes")
    parser.add_argument("--json-out", help="Write JSON report to this path")
    parser.add_argument("--md-out", help="Write Markdown report to this path")
    parser.add_argument("--now", help="Override current time (ISO-8601), for reproducible runs")
    parser.add_argument("--quiet", action="store_true", help="Only print the RESULT line")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        config = load_config(args.config)
        now = parse_iso(args.now) if args.now else datetime.now(timezone.utc)
    except (ConfigError, ValueError) as exc:
        print(f"CONFIG ERROR: {exc}", file=sys.stderr)
        return EXIT_CONFIG_ERROR

    results = run_checks(config, mode=args.mode, now=now)
    report = build_report(config, results, mode=args.mode, now=now)

    for target, content in ((args.json_out, json.dumps(report, indent=2) + "\n"),
                            (args.md_out, render_markdown(report))):
        if target:
            Path(target).parent.mkdir(parents=True, exist_ok=True)
            Path(target).write_text(content, encoding="utf-8")

    text = render_terminal(report)
    if args.quiet:
        text = next(line for line in text.splitlines() if line.startswith("RESULT:"))
    print(text)
    return EXIT_READY if report["ready"] else EXIT_NOT_READY


if __name__ == "__main__":
    sys.exit(main())
