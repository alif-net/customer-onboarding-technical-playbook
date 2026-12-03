"""Unit tests for scripts/verify_onboarding.py (stdlib unittest; also runs under pytest)."""

from __future__ import annotations

import copy
import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

import verify_onboarding as vo  # noqa: E402

NOW = datetime(2026, 12, 1, tzinfo=timezone.utc)
GOOD_CONFIG = ROOT / "config" / "demo-onboarding.json"
DRIFT_CONFIG = ROOT / "config" / "demo-onboarding-drift.json"


def load(path: Path = GOOD_CONFIG) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def by_id(results: list[vo.CheckResult]) -> dict[str, vo.CheckResult]:
    return {r.check_id: r for r in results}


class LoadConfigTests(unittest.TestCase):
    def test_bundled_configs_load(self):
        for path in (GOOD_CONFIG, DRIFT_CONFIG):
            self.assertIn("customer", vo.load_config(path))

    def test_missing_file_raises_config_error(self):
        with self.assertRaises(vo.ConfigError):
            vo.load_config(ROOT / "config" / "does-not-exist.json")

    def test_missing_keys_raise_config_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "partial.json"
            path.write_text(json.dumps({"customer": "x"}), encoding="utf-8")
            with self.assertRaises(vo.ConfigError) as ctx:
                vo.load_config(path)
            self.assertIn("api_base_url", str(ctx.exception))

    def test_invalid_json_raises_config_error(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "broken.json"
            path.write_text("{not json", encoding="utf-8")
            with self.assertRaises(vo.ConfigError):
                vo.load_config(path)


class IndividualCheckTests(unittest.TestCase):
    def setUp(self):
        self.cfg = load()

    def test_http_base_url_fails(self):
        self.cfg["api_base_url"] = "http://api.sandbox.example.com"
        self.assertEqual(vo.check_api_base_url(self.cfg).status, vo.FAIL)

    def test_region_outside_policy_fails(self):
        self.cfg["region"] = "us-east-1"
        result = vo.check_region(self.cfg)
        self.assertEqual(result.status, vo.FAIL)
        self.assertTrue(result.critical)

    def test_env_token_takes_precedence_and_live_mode_ignores_demo_token(self):
        ok = vo.check_credentials_present(self.cfg, {"ONBOARDING_API_TOKEN": "x"}, "live")
        self.assertEqual(ok.status, vo.PASS)
        missing = vo.check_credentials_present(self.cfg, {}, "live")
        self.assertEqual(missing.status, vo.FAIL)
        self.assertIn("ONBOARDING_API_TOKEN", missing.detail)

    def test_token_expiry_states(self):
        self.cfg["auth"]["token_expires_at"] = "2026-11-30T00:00:00Z"
        self.assertEqual(vo.check_token_expiry(self.cfg, NOW, 7).status, vo.FAIL)
        self.cfg["auth"]["token_expires_at"] = "2026-12-04T00:00:00Z"
        self.assertEqual(vo.check_token_expiry(self.cfg, NOW, 7).status, vo.WARN)
        self.cfg["auth"]["token_expires_at"] = "2027-06-01T00:00:00Z"
        self.assertEqual(vo.check_token_expiry(self.cfg, NOW, 7).status, vo.PASS)
        self.cfg["auth"]["token_expires_at"] = "not-a-date"
        self.assertEqual(vo.check_token_expiry(self.cfg, NOW, 7).status, vo.FAIL)

    def test_missing_scope_is_reported(self):
        self.cfg["auth"]["granted_scopes"] = ["shipments:read"]
        result = vo.check_scopes(self.cfg)
        self.assertEqual(result.status, vo.FAIL)
        self.assertIn("webhooks:manage", result.detail)

    def test_webhook_resilience_warns_but_is_not_blocking(self):
        self.cfg["webhook"]["timeout_seconds"] = 30
        self.cfg["webhook"]["max_retries"] = 0
        result = vo.check_webhook_resilience(self.cfg, 10)
        self.assertEqual(result.status, vo.WARN)
        self.assertFalse(result.critical)

    def test_drift_on_non_critical_key_is_warning(self):
        self.cfg["observed"]["sdk_version"] = "3.0.0"
        result = vo.check_environment_drift(self.cfg)
        self.assertEqual(result.status, vo.WARN)
        self.assertFalse(result.critical)

    def test_drift_on_critical_key_fails(self):
        self.cfg["observed"]["api_version"] = "2025-01-01"
        result = vo.check_environment_drift(self.cfg)
        self.assertEqual(result.status, vo.FAIL)
        self.assertTrue(result.critical)


class ProbeTests(unittest.TestCase):
    def probe(self, status, latency=100.0, error=None):
        return vo.check_probe("T-1", "probe", "/x",
                              lambda _path: vo.ProbeResult(status, latency, error), 800)

    def test_probe_outcomes(self):
        self.assertEqual(self.probe(200).status, vo.PASS)
        self.assertEqual(self.probe(200, latency=1500).status, vo.WARN)
        self.assertEqual(self.probe(503).status, vo.FAIL)
        self.assertIn("Auth rejected", self.probe(401).remediation)
        self.assertEqual(self.probe(None, None, "timed out").status, vo.FAIL)

    def test_simulated_prober_unknown_path_is_an_error(self):
        prober = vo.simulated_prober({"simulated_probes": {}})
        self.assertIsNotNone(prober("/unknown").error)


class EndToEndTests(unittest.TestCase):
    def test_good_config_is_ready(self):
        cfg = load()
        results = vo.run_checks(cfg, env={}, now=NOW)
        report = vo.build_report(cfg, results, mode="simulated", now=NOW)
        self.assertTrue(report["ready"])
        self.assertEqual(report["summary"]["FAIL"], 0)
        self.assertEqual(report["summary"]["total"], 11)

    def test_drift_config_is_not_ready_with_expected_blockers(self):
        cfg = load(DRIFT_CONFIG)
        results = vo.run_checks(cfg, env={}, now=NOW)
        report = vo.build_report(cfg, results, mode="simulated", now=NOW)
        self.assertFalse(report["ready"])
        for check_id in ("CFG-002", "AUTH-002", "AUTH-003", "HOOK-001", "DRIFT-001", "CONN-002"):
            self.assertIn(check_id, report["summary"]["blocking_checks"])
        self.assertNotIn("HOOK-002", report["summary"]["blocking_checks"])

    def test_warnings_alone_do_not_block_readiness(self):
        cfg = load()
        cfg["simulated_probes"]["/v1/health"]["latency_ms"] = 5000
        report = vo.build_report(cfg, vo.run_checks(cfg, env={}, now=NOW),
                                 mode="simulated", now=NOW)
        self.assertTrue(report["ready"])
        self.assertEqual(report["summary"]["WARN"], 1)

    def test_report_never_contains_secret_values(self):
        cfg = load()
        report = vo.build_report(cfg, vo.run_checks(cfg, env={}, now=NOW),
                                 mode="simulated", now=NOW)
        blob = json.dumps(report) + vo.render_markdown(report) + vo.render_terminal(report)
        self.assertNotIn(cfg["auth"]["demo_token"], blob)
        self.assertNotIn(cfg["webhook"]["demo_signing_secret"], blob)


class RenderingTests(unittest.TestCase):
    def setUp(self):
        cfg = load(DRIFT_CONFIG)
        self.report = vo.build_report(cfg, vo.run_checks(cfg, env={}, now=NOW),
                                      mode="simulated", now=NOW)

    def test_markdown_has_table_verdict_and_actions(self):
        md = vo.render_markdown(self.report)
        self.assertIn("**Verdict: NOT READY**", md)
        self.assertIn("| ID | Check | Status | Critical | Detail |", md)
        self.assertIn("## Next actions", md)
        self.assertIn("SIMULATED DEMO DATA", md)

    def test_terminal_has_result_and_blocking_lines(self):
        text = vo.render_terminal(self.report)
        self.assertIn("RESULT: NOT READY", text)
        self.assertIn("Blocking:", text)


class CliTests(unittest.TestCase):
    def run_cli(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = vo.main(list(args))
        return code, out.getvalue(), err.getvalue()

    def test_exit_codes(self):
        now = "2026-12-01T00:00:00Z"
        self.assertEqual(self.run_cli("--config", str(GOOD_CONFIG), "--now", now)[0],
                         vo.EXIT_READY)
        self.assertEqual(self.run_cli("--config", str(DRIFT_CONFIG), "--now", now)[0],
                         vo.EXIT_NOT_READY)
        code, _, err = self.run_cli("--config", "missing.json")
        self.assertEqual(code, vo.EXIT_CONFIG_ERROR)
        self.assertIn("CONFIG ERROR", err)

    def test_quiet_prints_only_result_line(self):
        _, out, _ = self.run_cli("--config", str(DRIFT_CONFIG), "--quiet")
        expected = ["RESULT: NOT READY  (2 pass / 2 warn / 7 fail)"]
        self.assertEqual(out.strip().splitlines(), expected)

    def test_report_files_are_written(self):
        with tempfile.TemporaryDirectory() as tmp:
            json_out = Path(tmp) / "out" / "r.json"
            md_out = Path(tmp) / "out" / "r.md"
            self.run_cli("--config", str(GOOD_CONFIG), "--json-out", str(json_out),
                         "--md-out", str(md_out))
            self.assertTrue(json.loads(json_out.read_text())["ready"])
            self.assertTrue(md_out.read_text().startswith("# Onboarding Readiness Report"))

    def test_good_config_is_not_mutated(self):
        cfg = load()
        snapshot = copy.deepcopy(cfg)
        vo.run_checks(cfg, env={}, now=NOW)
        self.assertEqual(cfg, snapshot)


if __name__ == "__main__":
    unittest.main()
