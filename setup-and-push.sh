#!/usr/bin/env bash
# =============================================================================
# setup-and-push.sh - customer-onboarding-technical-playbook
#
# Recreates the full repository from scratch, runs the test suite and doc
# checks, initializes Git, commits, and pushes to GitHub.
#
# Usage:
#   ./setup-and-push.sh                       # push via GitHub CLI if authenticated
#   ./setup-and-push.sh <remote-url>          # push to an existing empty repo
#   ./setup-and-push.sh git@github.com:alif-net/customer-onboarding-technical-playbook.git
#
# Environment overrides:
#   TARGET_DIR   where to create the repo   (default: ./customer-onboarding-technical-playbook)
#   GH_OWNER     GitHub owner for gh create (default: alif-net)
#   VISIBILITY   public | private           (default: public)
#   FORCE=1      allow writing into a non-empty TARGET_DIR (files are overwritten)
#   SKIP_PUSH=1  do everything except pushing
#
# All customer names, endpoints and metrics in the generated files are SIMULATED DEMO DATA.
# =============================================================================
set -euo pipefail

REPO_NAME="customer-onboarding-technical-playbook"
GH_OWNER="${GH_OWNER:-alif-net}"
VISIBILITY="${VISIBILITY:-public}"
TARGET_DIR="${TARGET_DIR:-$PWD/$REPO_NAME}"
REMOTE_URL="${1:-}"
COMMIT_MSG="Initial commit: customer onboarding technical playbook (simulated demo data)"

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  sed -n '2,23p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

case "$REMOTE_URL" in
  -h|--help) usage; exit 0 ;;
  "") ;;
  https://*|git@*|ssh://*) ;;
  *) die "remote URL must start with https://, git@ or ssh:// (got: $REMOTE_URL)" ;;
esac

case "$VISIBILITY" in
  public|private) ;;
  *) die "VISIBILITY must be 'public' or 'private'" ;;
esac

# --- 1. Preflight -------------------------------------------------------------
log "Preflight checks"
for cmd in python3 git; do
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' is required but not installed"
done
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' \
  || die "Python 3.10+ is required (found $(python3 --version 2>&1))"

SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

if [[ -d "$TARGET_DIR" ]] && [[ -n "$(ls -A "$TARGET_DIR")" ]] && [[ "${FORCE:-0}" != "1" ]]; then
  die "$TARGET_DIR exists and is not empty. Re-run with FORCE=1 to overwrite files, or set TARGET_DIR."
fi
mkdir -p "$TARGET_DIR"
TARGET_DIR="$(cd "$TARGET_DIR" && pwd)"
echo "Target directory: $TARGET_DIR"

write_file() {
  local rel="$1"
  mkdir -p "$(dirname "$TARGET_DIR/$rel")"
  cat > "$TARGET_DIR/$rel"
  echo "  wrote $rel"
}

# --- 2. Write files -----------------------------------------------------------
log "Writing repository files"

write_file '.github/workflows/ci.yml' <<'__EOF__GITHUB_WORKFLOWS_CI_YML__'
name: CI

on:
  push:
    branches: [main]
  pull_request:
  workflow_dispatch:

permissions:
  contents: read

concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true

jobs:
  test:
    name: Tests (Python ${{ matrix.python-version }})
    runs-on: ubuntu-latest
    strategy:
      fail-fast: false
      matrix:
        python-version: ["3.10", "3.12"]
    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-python@v5
        with:
          python-version: ${{ matrix.python-version }}

      - name: Byte-compile scripts and tests
        run: python -m py_compile scripts/*.py tests/*.py

      - name: Unit tests
        run: python -m unittest discover -s tests -v

  checks:
    name: Lint, docs & readiness dry-run
    runs-on: ubuntu-latest
    needs: test
    steps:
      - uses: actions/checkout@v4

      - uses: actions/setup-python@v5
        with:
          python-version: "3.12"

      - name: Install lint tools
        run: python -m pip install --upgrade pip && pip install -r requirements-dev.txt

      - name: Ruff (Python lint)
        run: ruff check .

      - name: ShellCheck (setup script)
        run: shellcheck setup-and-push.sh

      - name: Bash syntax check
        run: bash -n setup-and-push.sh

      - name: Markdown & docs checks
        run: python scripts/check_docs.py

      - name: Readiness dry-run - healthy demo customer (must pass)
        run: |
          python scripts/verify_onboarding.py \
            --config config/demo-onboarding.json \
            --json-out reports/demo-ready.json \
            --md-out reports/demo-ready.md
          cat reports/demo-ready.md >> "$GITHUB_STEP_SUMMARY"

      - name: Readiness dry-run - broken demo customer (must report NOT READY)
        run: |
          set +e
          python scripts/verify_onboarding.py \
            --config config/demo-onboarding-drift.json \
            --json-out reports/demo-drift.json \
            --md-out reports/demo-drift.md
          code=$?
          set -e
          echo "exit code: $code"
          test "$code" -eq 1

      - name: Upload readiness reports
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: readiness-reports
          path: reports/
          if-no-files-found: warn
__EOF__GITHUB_WORKFLOWS_CI_YML__

write_file '.gitignore' <<'__EOF__GITIGNORE__'
# Python
__pycache__/
*.py[cod]
.venv/
venv/
.pytest_cache/
.ruff_cache/

# Generated readiness reports
reports/

# Secrets - never commit credentials
.env
.env.*
*.pem
*.key

# OS / editor
.DS_Store
.idea/
.vscode/
__EOF__GITIGNORE__

write_file 'LICENSE' <<'__EOF_LICENSE__'
MIT License

Copyright (c) 2026 alif-net

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
__EOF_LICENSE__

write_file 'README.md' <<'__EOF_README_MD__'
# Customer Onboarding Technical Playbook

[![CI](https://github.com/alif-net/customer-onboarding-technical-playbook/actions/workflows/ci.yml/badge.svg)](https://github.com/alif-net/customer-onboarding-technical-playbook/actions/workflows/ci.yml)
![Python](https://img.shields.io/badge/python-3.10%2B-blue)
![Dependencies](https://img.shields.io/badge/runtime%20deps-stdlib%20only-brightgreen)
![Data](https://img.shields.io/badge/data-simulated%20demo-orange)

A practical playbook for **Technical Account Managers, Customer Success Engineers and
Solutions Engineers** who onboard customers onto a cloud API platform. It shows two skills
that rarely sit in the same portfolio:

1. **Explaining a cloud/API setup to non-technical stakeholders** - account sponsors,
   operations leads - in plain language with clear milestones.
2. **Making technical onboarding repeatable** - a scripted readiness check, an API/CLI
   quickstart, and a troubleshooting runbook with escalation rules and status templates.

> **All data is simulated.** "Nordwind Logistik GmbH (DEMO)" and "Alpenblick Retail AG (DEMO)"
> are fictional. Hosts use reserved `example.com` domains, tokens are fake, and metrics are
> illustrative. Nothing here represents a real customer, contract or production system.

## Why this exists

Onboarding usually fails in the gap between people, not inside the code: the sponsor
does not know what "scopes" or "webhook retries" mean, the customer engineer does not know
which setting differs between sandbox and production, and Engineering gets a ticket that
says "API broken" with no request ID.

This playbook closes those gaps:

| Problem | What this repo provides |
| --- | --- |
| Sponsors cannot follow technical status | [Executive vs. technical translation table](docs/architecture-and-stakeholder-guide.md#3-executive-vs-technical-translation-table) and milestone plan |
| Onboarding depends on one expert | [API & CLI quickstart](docs/api-and-cli-quickstart.md) plus an 11-check readiness script |
| "Works in sandbox, fails in prod" | Drift check comparing expected vs observed versions, region policy check |
| Slow, vague escalations | [Runbook](runbooks/troubleshooting-and-escalation.md) with escalation triggers and an evidence package |
| Inconsistent customer communication | Status templates: acknowledgment, ongoing update, resolution/RCA (English + German) |

## Architecture flow

```mermaid
flowchart LR
    APP["Customer app"] -- "OAuth2 token" --> AUTH["Auth service"]
    APP -- "HTTPS API calls" --> GW["API gateway"]
    GW --> API["Backend API service"]
    API --> Q[("Event queue")]
    Q --> WK["Webhook worker"]
    WK -- "signed webhook" --> RX["Customer webhook receiver"]
    GW -.-> OBS["Logs, metrics, alerts"]
    API -.-> OBS
    WK -.-> OBS
```

Full diagrams (architecture + onboarding sequence) and the stakeholder guide:
[docs/architecture-and-stakeholder-guide.md](docs/architecture-and-stakeholder-guide.md).

## Readiness checker in 30 seconds

No dependencies, no network needed in the default `simulated` mode.

```bash
git clone https://github.com/alif-net/customer-onboarding-technical-playbook.git
cd customer-onboarding-technical-playbook

# Healthy demo customer -> READY (exit code 0)
python3 scripts/verify_onboarding.py --config config/demo-onboarding.json

# Broken demo customer -> NOT READY (exit code 1) with a remediation for every failure
python3 scripts/verify_onboarding.py --config config/demo-onboarding-drift.json \
  --md-out reports/readiness.md

# Unit tests
python3 -m unittest discover -s tests -v
```

Example output (healthy demo customer):

```text
Onboarding readiness: Nordwind Logistik GmbH (DEMO) [sandbox] (SIMULATED DEMO DATA)
------------------------------------------------------------------------------
[PASS] CFG-001   API base URL uses HTTPS                    https://api.sandbox.example.com
[PASS] CFG-002   Region matches data-residency policy       eu-central-1 is in allowed regions ...
[PASS] AUTH-001  API credentials present                    client_id=demo-client-nordwind-001, ...
[PASS] AUTH-003  Required OAuth scopes granted              3 required scope(s) granted
[PASS] DRIFT-001 Environment drift (expected vs observed)   3 setting(s) match
[PASS] CONN-002  Authenticated smoke call                   GET /v1/account -> HTTP 200 in 231 ms
...
RESULT: READY  (11 pass / 0 warn / 0 fail)
```

| Exit code | Meaning |
| --- | --- |
| `0` | READY - no blocking failures |
| `1` | NOT READY - at least one blocking failure |
| `2` | CONFIG ERROR |

Because it uses exit codes and writes JSON/Markdown reports, the same script works as a
go-live gate in CI, a cron health check, or a live screen-share during an onboarding call.

## Repository structure

```text
customer-onboarding-technical-playbook/
├── README.md
├── LICENSE
├── pyproject.toml                         # ruff + pytest config
├── requirements-dev.txt                   # dev tooling only; runtime is stdlib
├── setup-and-push.sh                      # recreate repo from scratch, test, commit, push
├── .gitignore
├── .github/workflows/ci.yml               # tests, ruff, shellcheck, doc checks, dry-runs
├── config/
│   ├── demo-onboarding.json               # healthy simulated customer
│   └── demo-onboarding-drift.json         # intentionally broken simulated customer
├── docs/
│   ├── architecture-and-stakeholder-guide.md
│   └── api-and-cli-quickstart.md
├── runbooks/
│   └── troubleshooting-and-escalation.md
├── scripts/
│   ├── verify_onboarding.py               # readiness checker CLI
│   └── check_docs.py                      # link / mermaid / fence checks for CI
└── tests/
    └── test_verify_onboarding.py
```

## Two-minute review guide (for recruiters and interviewers)

| Time | Look at | What it shows |
| --- | --- | --- |
| 0:00 | This README and the CI badge | Scope, honesty about demo data, working automation |
| 0:30 | [Translation table](docs/architecture-and-stakeholder-guide.md#3-executive-vs-technical-translation-table) | Can explain SLOs, auth and data residency to a sponsor |
| 1:00 | [Status templates](runbooks/troubleshooting-and-escalation.md#5-customer-facing-status-update-templates) | Calm, structured customer communication, incl. German |
| 1:30 | [`verify_onboarding.py`](scripts/verify_onboarding.py) and the Actions run summary | Turns a checklist into a tested, CI-ready tool |

## What I would add in a real deployment

- Pull `observed` values automatically from the customer's `/v1/account` response instead
  of a config file.
- Push readiness results to the CRM / customer success platform as an onboarding health score.
- Post the Markdown report to the shared customer Slack/Teams channel on every run.
- Track time-to-first-successful-call and time-to-go-live as onboarding KPIs per segment.

## Skills demonstrated

Customer onboarding and stakeholder management · executive communication · incident
communication · OAuth2 and API troubleshooting · webhooks and retry semantics ·
Linux/Docker/AWS CLI diagnostics · Python CLI tooling with unit tests ·
GitHub Actions CI · EU data-residency awareness for DACH customers.

## License

MIT - see [LICENSE](LICENSE).
__EOF_README_MD__

write_file 'config/demo-onboarding-drift.json' <<'__EOF_CONFIG_DEMO_ONBOARDING_DRIFT_JSON__'
{
  "demo": true,
  "_notice": "SIMULATED DEMO DATA - intentionally broken config used to demonstrate failure handling.",
  "customer": "Alpenblick Retail AG (DEMO)",
  "environment": "production",
  "api_base_url": "https://api.example.com",
  "region": "us-east-1",
  "allowed_regions": ["eu-central-1", "eu-central-2"],
  "auth": {
    "client_id": "demo-client-alpenblick-007",
    "token_env": "ONBOARDING_API_TOKEN",
    "demo_token": "demo-token-not-a-real-secret",
    "token_expires_at": "2025-06-30T00:00:00Z",
    "required_scopes": ["orders:read", "orders:write", "webhooks:manage"],
    "granted_scopes": ["orders:read"]
  },
  "webhook": {
    "url": "http://alpenblick-demo.example.com/hooks",
    "timeout_seconds": 30,
    "max_retries": 0,
    "signing_secret_env": "ONBOARDING_WEBHOOK_SECRET"
  },
  "expected": {
    "api_version": "2026-10-01",
    "sdk_version": "3.4.0",
    "tls_min_version": "1.2"
  },
  "observed": {
    "api_version": "2025-04-15",
    "sdk_version": "3.1.2",
    "tls_min_version": "1.2"
  },
  "drift_policy": {
    "critical_keys": ["api_version", "tls_min_version"]
  },
  "thresholds": {
    "max_latency_ms": 800,
    "token_expiry_warning_days": 7,
    "max_webhook_timeout_seconds": 10
  },
  "probe_paths": {
    "health": "/v1/health",
    "smoke": "/v1/account"
  },
  "simulated_probes": {
    "/v1/health": {"status_code": 200, "latency_ms": 1240},
    "/v1/account": {"status_code": 401, "latency_ms": 95}
  }
}
__EOF_CONFIG_DEMO_ONBOARDING_DRIFT_JSON__

write_file 'config/demo-onboarding.json' <<'__EOF_CONFIG_DEMO_ONBOARDING_JSON__'
{
  "demo": true,
  "_notice": "SIMULATED DEMO DATA - fictional customer, reserved example.com domains, fake tokens.",
  "customer": "Nordwind Logistik GmbH (DEMO)",
  "environment": "sandbox",
  "api_base_url": "https://api.sandbox.example.com",
  "region": "eu-central-1",
  "allowed_regions": ["eu-central-1", "eu-central-2"],
  "auth": {
    "client_id": "demo-client-nordwind-001",
    "token_env": "ONBOARDING_API_TOKEN",
    "demo_token": "demo-token-not-a-real-secret",
    "token_expires_at": "2099-12-31T00:00:00Z",
    "required_scopes": ["shipments:read", "shipments:write", "webhooks:manage"],
    "granted_scopes": ["shipments:read", "shipments:write", "webhooks:manage", "account:read"]
  },
  "webhook": {
    "url": "https://hooks.nordwind-demo.example.com/events",
    "timeout_seconds": 5,
    "max_retries": 3,
    "signing_secret_env": "ONBOARDING_WEBHOOK_SECRET",
    "demo_signing_secret": "demo-signing-secret-not-real"
  },
  "expected": {
    "api_version": "2026-10-01",
    "sdk_version": "3.4.0",
    "tls_min_version": "1.2"
  },
  "observed": {
    "api_version": "2026-10-01",
    "sdk_version": "3.4.0",
    "tls_min_version": "1.2"
  },
  "drift_policy": {
    "critical_keys": ["api_version", "tls_min_version"]
  },
  "thresholds": {
    "max_latency_ms": 800,
    "token_expiry_warning_days": 7,
    "max_webhook_timeout_seconds": 10
  },
  "probe_paths": {
    "health": "/v1/health",
    "smoke": "/v1/account"
  },
  "simulated_probes": {
    "/v1/health": {"status_code": 200, "latency_ms": 142},
    "/v1/account": {"status_code": 200, "latency_ms": 231}
  }
}
__EOF_CONFIG_DEMO_ONBOARDING_JSON__

write_file 'docs/api-and-cli-quickstart.md' <<'__EOF_DOCS_API_AND_CLI_QUICKSTART_MD__'
# API & CLI Onboarding Quickstart

> **SIMULATED DEMO DATA.** Endpoints such as `api.sandbox.example.com` are reserved
> example domains and do not resolve to a real service. The `curl` commands show the
> exact shape of a real integration; the readiness checker runs fully offline in
> `simulated` mode so anyone can try it.

Target time: **under 30 minutes** from "credentials received" to "readiness report = READY".

## 0. Prerequisites

| Need | Check command | Expected |
| --- | --- | --- |
| Python 3.10+ | `python3 --version` | `Python 3.10` or newer |
| curl | `curl --version` | any recent version |
| jq (optional, for pretty JSON) | `jq --version` | `jq-1.6` or newer |
| Outbound HTTPS to the API host | `curl -sS -o /dev/null -w '%{http_code}\n' https://api.sandbox.example.com/v1/health` | `200` on a real platform; on this demo the host does not exist |

## 1. Set up your environment

Keep secrets in environment variables or your CI secret store, never in Git.

```bash
# Values below are SIMULATED placeholders from the demo welcome pack.
export ONBOARDING_API_BASE="https://api.sandbox.example.com"
export ONBOARDING_CLIENT_ID="demo-client-nordwind-001"
export ONBOARDING_CLIENT_SECRET="paste-from-secure-welcome-pack"
export ONBOARDING_WEBHOOK_SECRET="paste-from-secure-welcome-pack"
```

To persist them locally without committing them, put the same lines in a `.env` file
(already in `.gitignore`) and load it with `set -a; source .env; set +a`.

## 2. Authenticate (OAuth2 client credentials)

```bash
export ONBOARDING_API_TOKEN="$(
  curl -sS -X POST "$ONBOARDING_API_BASE/oauth/token" \
    -H 'Content-Type: application/x-www-form-urlencoded' \
    --data-urlencode 'grant_type=client_credentials' \
    --data-urlencode "client_id=$ONBOARDING_CLIENT_ID" \
    --data-urlencode "client_secret=$ONBOARDING_CLIENT_SECRET" \
    --data-urlencode 'scope=shipments:read shipments:write webhooks:manage' \
  | jq -r '.access_token'
)"

# Sanity check without printing the secret:
echo "token length: ${#ONBOARDING_API_TOKEN}"
```

Tokens are short-lived. Request a new one when you get `401` with
`"error": "token_expired"`; do not hard-code a token in application config.

## 3. Health and smoke verification

```bash
# 3a. Unauthenticated health check - proves DNS, TLS and network path.
curl -sS -i "$ONBOARDING_API_BASE/v1/health"

# 3b. Authenticated smoke call - proves token, scopes and API version.
curl -sS -i "$ONBOARDING_API_BASE/v1/account" \
  -H "Authorization: Bearer $ONBOARDING_API_TOKEN" \
  -H 'Api-Version: 2026-10-01'

# 3c. Timing breakdown when something feels slow.
curl -sS -o /dev/null "$ONBOARDING_API_BASE/v1/health" \
  -w 'dns=%{time_namelookup}s tls=%{time_appconnect}s ttfb=%{time_starttransfer}s total=%{time_total}s\n'
```

Every response carries an `X-Request-Id` header. **Copy it into any support ticket.**

## 4. Run the readiness checker

The checker validates config, auth, webhook settings, region policy, environment drift
and connectivity, then prints a pass/fail report.

```bash
# Offline demo - no network, uses simulated probe results from the config file.
python3 scripts/verify_onboarding.py --config config/demo-onboarding.json

# Same, plus report files for the onboarding record / CI artifact.
python3 scripts/verify_onboarding.py --config config/demo-onboarding.json \
  --json-out reports/readiness.json --md-out reports/readiness.md

# See what a broken onboarding looks like (exit code 1).
python3 scripts/verify_onboarding.py --config config/demo-onboarding-drift.json

# Against a real endpoint: tokens come only from env vars, demo values are ignored.
python3 scripts/verify_onboarding.py --config my-customer.json --mode live
```

### Checks performed

| ID | Check | Blocking on fail | Why it matters |
| --- | --- | --- | --- |
| CFG-001 | API base URL uses HTTPS | yes | Plain HTTP is rejected by the gateway |
| CFG-002 | Region is in the allowed list | yes | Data-residency commitment (EU) |
| AUTH-001 | Client ID and token present | yes | Nothing works without them |
| AUTH-002 | Token not expired (warn < 7 days) | yes if expired | Most common "it worked yesterday" ticket |
| AUTH-003 | Required scopes granted | yes | Causes `403` on specific endpoints only |
| HOOK-001 | Webhook URL uses HTTPS | yes | Deliveries are only sent to HTTPS |
| HOOK-002 | Webhook timeout ≤ 10 s and retries ≥ 1 | no (warn) | Slow receivers cause duplicate/late events |
| HOOK-003 | Webhook signing secret configured | yes | Receiver must verify payload authenticity |
| DRIFT-001 | Expected vs observed versions match | yes for critical keys | Sandbox vs production mismatch |
| CONN-001 | `/v1/health` reachable, latency ≤ threshold | yes (latency = warn) | Network, DNS, TLS, proxy |
| CONN-002 | `/v1/account` authenticated call succeeds | yes | End-to-end auth proof |

### Exit codes

| Code | Meaning | Typical use |
| --- | --- | --- |
| `0` | READY - no blocking failures (warnings allowed) | Go-live gate passes |
| `1` | NOT READY - at least one blocking failure | CI job fails, TAM follows up |
| `2` | CONFIG ERROR - file missing, invalid JSON, required keys missing | Fix the config first |

### Config file reference

Start from `config/demo-onboarding.json`. Key fields:

- `api_base_url`, `region`, `allowed_regions` - where the client connects.
- `auth.token_env` - name of the env var holding the token (the value is never stored).
- `auth.token_expires_at` - ISO-8601 timestamp, used for rotation warnings.
- `auth.required_scopes` / `auth.granted_scopes` - from the onboarding form vs the console.
- `webhook.*` - receiver URL, timeout, retries, name of the signing-secret env var.
- `expected` / `observed` - baseline versions vs what the customer environment reports.
- `drift_policy.critical_keys` - which drifted keys block go-live.
- `simulated_probes` - canned HTTP results used only in `simulated` mode.

`demo_token` and `demo_signing_secret` exist only so the demo runs offline. They are
ignored in `live` mode.

## 5. Common setup mistakes

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `401 invalid_token` right after copy-paste | Trailing newline or quotes in the token | `export` again using `$(...)` as in step 2; check `${#ONBOARDING_API_TOKEN}` |
| `401 token_expired` on a machine that was fine yesterday | Token reused instead of refreshed, or server clock skew | Refresh token on `401`; run `timedatectl` and enable NTP |
| `403 insufficient_scope` on one endpoint only | Scope missing from the consent | Admin re-consents with the missing scope (see `AUTH-003`) |
| `curl: (60) SSL certificate problem` | Corporate TLS-inspection proxy | Add the corporate CA to the trust store; do not use `-k` in production |
| Works in sandbox, fails in production | Sandbox credentials or old `Api-Version` in prod config | Use production credentials; compare `expected` vs `observed` (`DRIFT-001`) |
| Webhooks arrive twice | Receiver responds slower than the 5 s timeout, so delivery is retried | Return `2xx` immediately, process async, de-duplicate on `event_id` |
| Webhooks never arrive | Receiver URL is HTTP, behind a firewall, or returns `3xx` | HTTPS only, allow-list platform egress IPs, no redirects |
| Timeouts only from the office network | Proxy or firewall egress rule | Test from a cloud shell; ask network team to allow the API host on 443 |

Next: if a check still fails, follow
[the troubleshooting & escalation runbook](../runbooks/troubleshooting-and-escalation.md).
__EOF_DOCS_API_AND_CLI_QUICKSTART_MD__

write_file 'docs/architecture-and-stakeholder-guide.md' <<'__EOF_DOCS_ARCHITECTURE_AND_STAKEHOLDER_GUIDE_MD__'
# Architecture & Stakeholder Guide

> **SIMULATED DEMO DATA.** "Nordwind Logistik GmbH (DEMO)" is a fictional customer.
> All hostnames use the reserved `example.com` domain. No real contract, customer or
> production system is represented here.

This guide is written for two audiences at once:

- **Account sponsors and operations leads** who need to know *what* is being connected,
  *what could go wrong*, and *when* they will be live.
- **Customer engineers** who need to know *how* traffic, authentication and logging work
  so they can integrate and troubleshoot without waiting on us.

## 1. Architecture at a glance

```mermaid
flowchart LR
    subgraph Customer["Customer side - Nordwind DEMO"]
        APP["Customer app / ERP connector"]
        HOOKRX["Webhook receiver<br/>hooks.nordwind-demo.example.com"]
    end

    subgraph Edge["Platform edge - eu-central-1"]
        GW["API gateway<br/>TLS 1.2+, rate limits"]
        AUTH["Auth service<br/>OAuth2 client credentials"]
    end

    subgraph Core["Platform core - eu-central-1"]
        API["Shipments API service"]
        Q[("Event queue")]
        WK["Webhook worker<br/>signs + retries deliveries"]
        DB[("Managed database<br/>encrypted at rest")]
    end

    subgraph Obs["Observability"]
        LOGS["Structured logs<br/>request_id per call"]
        MET["Metrics & SLO dashboard"]
        ALERT["Alerting / on-call"]
    end

    APP -- "step 1: token request" --> AUTH
    APP -- "step 2: HTTPS + Bearer token" --> GW
    GW -- "validate token" --> AUTH
    GW --> API
    API --> DB
    API -- "step 3: publish event" --> Q
    Q --> WK
    WK -- "step 4: signed POST, retries" --> HOOKRX

    GW -.-> LOGS
    API -.-> LOGS
    WK -.-> LOGS
    LOGS -.-> MET
    MET -.-> ALERT
```

**Reading the diagram:**

1. The customer app exchanges its client ID and secret for a short-lived access token.
2. Every API call goes through the gateway, which checks the token, scopes and rate limits
   before anything reaches the business logic.
3. Changes (for example "shipment delivered") are published as events.
4. A worker delivers each event to the customer's webhook receiver, signed with a shared
   secret, and retries on failure.

Everything leaves a log line with a `request_id`. That ID is the single most useful
thing a customer can send us when something breaks.

## 2. Onboarding sequence

```mermaid
sequenceDiagram
    autonumber
    participant SP as Account sponsor
    participant CE as Customer engineer
    participant TAM as TAM / Solutions Engineer
    participant PL as Platform - sandbox
    participant ENG as Platform Engineering

    SP->>TAM: Kickoff - goals, go-live date, success criteria
    TAM->>SP: Plain-language plan, milestones, risks
    TAM->>CE: Welcome pack - sandbox credentials, quickstart, runbook
    CE->>PL: Request token (client credentials)
    PL-->>CE: Access token (scoped, expiring)
    CE->>PL: GET /v1/health and GET /v1/account
    PL-->>CE: 200 OK with request_id
    CE->>TAM: Run verify_onboarding.py, share readiness report
    alt Report = NOT READY
        TAM->>CE: Walk through failed checks using the runbook
        TAM->>ENG: Escalate only if a platform-side defect is confirmed
        ENG-->>TAM: Fix / workaround + ETA
    else Report = READY
        TAM->>SP: Go-live readiness summary (no jargon)
        SP->>TAM: Go-live sign-off
    end
    TAM->>CE: Switch to production credentials, re-run checks
    TAM->>SP: 30-day health review scheduled
```

## 3. Executive vs. technical translation table

Use the left column in sponsor meetings and status emails. Use the right column with
engineers. Never mix them in the same sentence.

| Topic | What the executive hears | What the engineer needs |
| --- | --- | --- |
| Reliability | "The service is designed to be available 99.9% of the time; that is under 45 minutes of disruption a month. We report against this monthly." | SLO 99.9% monthly on `/v1/*` 2xx+4xx ratio; p95 latency target < 800 ms; error budget ≈ 43 min/month; burn-rate alerts at 2x and 10x. |
| Security boundary | "Only your approved system can talk to the platform, and it only gets the permissions you signed off." | OAuth2 client credentials; least-privilege scopes (`shipments:read`, `shipments:write`, `webhooks:manage`); tokens expire; TLS 1.2+ enforced at the gateway. |
| Data location | "Your data stays in the EU (Frankfurt region), as agreed in the contract." | Workloads and database pinned to `eu-central-1`; readiness check `CFG-002` blocks any non-EU region. |
| Notifications | "When something changes, your system is told automatically within seconds, and we retry if your side is briefly unavailable." | Signed webhook POST (HMAC), 5 s timeout, 3 retries with exponential backoff; receiver must return 2xx fast and process async. |
| Change safety | "Updates are tested in a safe copy of the system before they touch real operations." | Separate sandbox and production credentials; pinned `api_version`; drift check `DRIFT-001` compares expected vs observed versions. |
| Incident handling | "If something goes wrong you get a first update within 30 minutes and regular updates until it is fixed, plus a written review." | Sev definitions, escalation triggers and status templates in [the runbook](../runbooks/troubleshooting-and-escalation.md). |
| Go-live readiness | "We have an objective checklist. Green means ready; anything red has an owner and a date." | `scripts/verify_onboarding.py` - 11 checks, exit code 0 = ready, 1 = blocked, JSON/Markdown report for the record. |

## 4. Onboarding milestones (simulated plan)

| # | Milestone | Owner | Exit criteria | Sponsor-facing wording |
| --- | --- | --- | --- | --- |
| M1 | Kickoff & success criteria | TAM + sponsor | Goals, go-live date, contacts agreed | "We agree what success looks like." |
| M2 | Sandbox access | TAM | Credentials delivered, quickstart shared | "Your team can start building safely." |
| M3 | First successful API call | Customer engineer | `CONN-001` and `CONN-002` pass | "Systems are talking to each other." |
| M4 | Webhooks verified | Customer engineer | `HOOK-001..003` pass, test event received | "Automatic updates are working." |
| M5 | Readiness review | TAM | Report = READY, no blocking checks | "Objective green light for go-live." |
| M6 | Production go-live | Customer + TAM | Prod checks pass, hypercare started | "Live, with extra monitoring for 2 weeks." |
| M7 | 30-day health review | TAM + sponsor | SLO report, open items, next goals | "Is it delivering the value we agreed?" |

## 5. Questions sponsors usually ask (and short answers)

- **"What do you need from us?"** One engineer for about 2-3 days of integration work,
  an admin to approve API permissions, and a contact for incidents.
- **"What is the biggest risk?"** Configuration mismatches between test and live setups.
  The readiness check catches these before go-live rather than after.
- **"How will we know it is working?"** A monthly reliability summary, plus the go-live
  readiness report kept on record.
__EOF_DOCS_ARCHITECTURE_AND_STAKEHOLDER_GUIDE_MD__

write_file 'pyproject.toml' <<'__EOF_PYPROJECT_TOML__'
[project]
name = "customer-onboarding-technical-playbook"
version = "1.0.0"
description = "TAM / Solutions Engineering onboarding playbook with a readiness checker (simulated demo data)."
requires-python = ">=3.10"
license = { text = "MIT" }

[tool.ruff]
line-length = 100
target-version = "py310"

[tool.ruff.lint]
select = ["E", "F", "W", "I", "B", "UP"]

[tool.pytest.ini_options]
testpaths = ["tests"]
__EOF_PYPROJECT_TOML__

write_file 'requirements-dev.txt' <<'__EOF_REQUIREMENTS_DEV_TXT__'
# Runtime has no third-party dependencies (Python standard library only).
# Development / CI tooling:
ruff>=0.5,<1.0
pytest>=8.0
__EOF_REQUIREMENTS_DEV_TXT__

write_file 'runbooks/troubleshooting-and-escalation.md' <<'__EOF_RUNBOOKS_TROUBLESHOOTING_AND_ESCALATION_MD__'
# Troubleshooting & Escalation Runbook

> **SIMULATED DEMO DATA.** Customer names, hosts, request IDs and timings are fictional.
> Commands are real and safe to run; hostnames use reserved `example.com` domains.

**Audience:** TAM / Customer Success Engineer on first response, customer engineers.
**Goal:** reach a confident diagnosis in under 30 minutes, escalate with evidence,
and keep the customer informed on a predictable rhythm.

## How to use this runbook

1. Run the readiness checker first - it tells you which section to open.

   ```bash
   python3 scripts/verify_onboarding.py --config <customer-config>.json \
     --json-out reports/triage.json --md-out reports/triage.md
   ```

2. Map the failing check to a section:

   | Failing check | Go to |
   | --- | --- |
   | AUTH-001, AUTH-002, AUTH-003, CONN-002 returning 401/403 | [1. Auth & token errors](#1-auth--token-errors) |
   | HOOK-001..003, CONN-001 slow or failing, 5xx | [2. Webhook & API timeouts](#2-webhook--api-timeouts) |
   | DRIFT-001, CFG-002, "works in sandbox, not in prod" | [3. Environment drift](#3-environment-drift) |

3. Set a severity, start the update clock, and use the templates in section 5.

### Severity matrix

| Sev | Definition | First customer update | Update cadence | Escalate to Engineering |
| --- | --- | --- | --- | --- |
| Sev 1 | Production down or data at risk for the customer | 15 min | every 30 min | Immediately (page on-call) |
| Sev 2 | Production degraded, workaround painful or none | 30 min | every 60 min | Within 30 min if not resolved by runbook |
| Sev 3 | Sandbox/onboarding blocked, go-live date at risk | 4 business hours | daily | If platform defect confirmed |
| Sev 4 | Question or minor issue, no deadline impact | 1 business day | on change | Not normally |

---

## 1. Auth & token errors

### Symptoms

- `401 Unauthorized` with `invalid_token` or `token_expired`.
- `403 Forbidden` with `insufficient_scope` on some endpoints, not all.
- Intermittent `401` across a fleet of servers (some nodes OK, some not).

### Checks

```bash
# 1. Is a token present at all? (prints length, never the value)
echo "token length: ${#ONBOARDING_API_TOKEN}"

# 2. Reproduce with full headers; note X-Request-Id and the error body.
curl -sS -i "$ONBOARDING_API_BASE/v1/account" \
  -H "Authorization: Bearer $ONBOARDING_API_TOKEN" | sed -n '1,20p'

# 3. If the token is a JWT, inspect expiry and scopes locally (no secret leaves the machine).
python3 - <<'PY'
import base64, json, os, datetime
parts = os.environ["ONBOARDING_API_TOKEN"].split(".")
if len(parts) == 3:
    body = json.loads(base64.urlsafe_b64decode(parts[1] + "=" * (-len(parts[1]) % 4)))
    print("exp:", datetime.datetime.fromtimestamp(body.get("exp", 0), datetime.timezone.utc))
    print("scope:", body.get("scope"))
else:
    print("opaque token - check expiry in the customer console")
PY

# 4. Clock skew: tokens are rejected if the client clock is off by minutes.
timedatectl status | grep -E 'System clock synchronized|NTP service'
date -u
```

### Likely causes & fixes

| Finding | Fix | Owner |
| --- | --- | --- |
| Token length 0 or unexpected | Secret not injected in that environment/CI job | Customer engineer |
| `exp` in the past | Refresh on `401`; never cache tokens beyond `expires_in` | Customer engineer |
| Missing scope | Admin re-consents app with required scopes | Customer admin, TAM guides |
| Clock not synchronized | Enable NTP (`sudo timedatectl set-ntp true`) | Customer ops |
| Correct token, correct scopes, still 401 for multiple customers | Possible platform auth incident | **Escalate** |

### Escalate to Engineering when

- Valid, unexpired token with correct scopes returns `401` and you have 3+ request IDs.
- More than one customer reports auth failures in the same 15-minute window.
- The auth service status page or internal alerts show errors.

---

## 2. Webhook & API timeouts

### Symptoms

- Client sees `504 Gateway Timeout` or socket timeouts.
- Webhooks arrive late, out of order, or twice.
- `CONN-001` warns on latency above threshold.

### Checks

```bash
# 1. Where is the time going? DNS vs TLS vs server processing.
for i in 1 2 3 4 5; do
  curl -sS -o /dev/null "$ONBOARDING_API_BASE/v1/health" \
    -w 'dns=%{time_namelookup} tls=%{time_appconnect} ttfb=%{time_starttransfer} total=%{time_total} code=%{http_code}\n'
done

# 2. DNS and TLS path from the customer network.
dig +short api.sandbox.example.com
openssl s_client -connect api.sandbox.example.com:443 -servername api.sandbox.example.com \
  </dev/null 2>/dev/null | grep -E 'Protocol|Cipher|Verify return code'

# 3. Webhook receiver: how long does it take to answer? (must be well under 5 s)
curl -sS -o /dev/null -w 'receiver total=%{time_total}s code=%{http_code}\n' \
  -X POST https://hooks.nordwind-demo.example.com/events \
  -H 'Content-Type: application/json' -d '{"event_id":"evt_demo_test","type":"ping"}'

# 4. Receiver logs (pick what matches the customer's stack).
docker logs --since 30m webhook-receiver 2>&1 | grep -Ei 'timeout|error|5[0-9]{2}' | tail -50
journalctl -u webhook-receiver --since '30 min ago' --no-pager | tail -50
aws logs tail /demo/nordwind/webhook-receiver --since 30m --filter-pattern '"ERROR"'
```

### Likely causes & fixes

| Finding | Fix | Owner |
| --- | --- | --- |
| High `dns=` time | Fix resolver / use regional DNS | Customer ops |
| High `tls=` time only from office | TLS-inspection proxy; allow-list API host | Customer network team |
| Receiver total > 5 s | Return `202` immediately, queue the work | Customer engineer |
| Duplicate webhooks | Expected with retries; de-duplicate on `event_id` | Customer engineer |
| High `ttfb=` from multiple networks and regions | Platform-side latency | **Escalate** |
| `5xx` from the API for > 5 min | Platform incident | **Escalate** |

### Escalate to Engineering when

- p95 latency > 2x the SLO threshold from two independent networks for > 10 minutes.
- `5xx` error rate > 1% for > 5 minutes on any production endpoint.
- Webhook deliveries are delayed > 15 minutes while the receiver answers fast.

---

## 3. Environment drift

### Symptoms

- "It works in sandbox but not in production."
- New fields missing or validation errors after a deploy on the customer side.
- `DRIFT-001` fails or `CFG-002` reports a non-EU region.

### Checks

```bash
# 1. Compare what the checker expects vs what the environment reports.
python3 scripts/verify_onboarding.py --config config/<customer>-production.json --json-out /tmp/prod.json
python3 scripts/verify_onboarding.py --config config/<customer>-sandbox.json --json-out /tmp/sbx.json
jq -r '.checks[] | select(.check_id=="DRIFT-001") | .detail' /tmp/prod.json /tmp/sbx.json

# 2. Which API version is the client actually sending?
grep -RIni --include='*.env' --include='*.yml' --include='*.yaml' --include='*.json' \
  'api[-_]version' ./config ./deploy 2>/dev/null

# 3. Which SDK version is installed in the running container?
docker exec <container> pip show demo-platform-sdk 2>/dev/null | grep -i '^version'

# 4. Which region/profile is the AWS CLI pointing at?
aws configure list
aws sts get-caller-identity --query 'Account' --output text
```

### Likely causes & fixes

| Finding | Fix | Owner |
| --- | --- | --- |
| Prod uses old `api_version` | Pin `Api-Version` header in prod config to the baseline | Customer engineer |
| SDK version differs between environments | Lock dependency versions (`requirements.txt` / lockfile) | Customer engineer |
| Sandbox credentials in prod | Swap to prod credentials from the secret store | Customer engineer |
| Region is not in the allowed list | Re-point client to EU endpoint; confirm with DPO | Customer + TAM |
| Baseline itself is wrong after a platform release | Update baseline + release notes | **Escalate** to Product/Engineering |

---

## 4. Escalation package (send to Engineering)

Engineering can act in minutes instead of hours when the ticket contains:

```text
Title:      [Sev2][DEMO] Nordwind Logistik GmbH - 5xx on POST /v1/shipments since 09:42 CET
Customer:   Nordwind Logistik GmbH (DEMO), environment: production, region eu-central-1
Impact:     ~30% of shipment creations failing; warehouse dispatch delayed (customer-reported)
Started:    2026-11-18 09:42 CET (first failing request_id: req_demo_8f2c1a)
Evidence:   5 request IDs, curl -w timing output, readiness report (reports/triage.md)
Ruled out:  token/scopes (AUTH-* pass), customer network (fails from 2 networks), drift (DRIFT-001 pass)
Ask:        Confirm platform-side cause and ETA; customer update due 10:45 CET
TAM owner:  on-call TAM (demo)
```

---

## 5. Customer-facing status update templates

Rules: plain language, no blame, say what is known, what is being done, and when the
next update will come. Always send the next update on time, even if nothing changed.

### 5.1 Initial acknowledgment

```text
Subject: [Investigating] API errors affecting shipment creation - Nordwind (DEMO)

Hello <name>,

We have confirmed that some shipment requests from your production system are failing
since about 09:42 CET. Our team is actively investigating, and Engineering is engaged.

What we know: about 3 in 10 shipment creations return an error. Existing shipments
and tracking are not affected.
What you can do now: failed requests can be safely retried; no data has been lost.

Next update: by 10:45 CET, or sooner if anything changes.

<TAM name>, Technical Account Manager
```

German version for DACH sponsors:

```text
Betreff: [In Untersuchung] API-Fehler bei der Sendungserstellung - Nordwind (DEMO)

Hallo <Name>,

wir haben bestätigt, dass seit ca. 09:42 Uhr ein Teil der Sendungsanfragen aus Ihrem
Produktivsystem fehlschlägt. Unser Team untersucht das Problem, Engineering ist eingebunden.

Bekannter Stand: Etwa 3 von 10 Sendungserstellungen schlagen fehl. Bestehende Sendungen
und das Tracking sind nicht betroffen.
Was Sie jetzt tun können: Fehlgeschlagene Anfragen können gefahrlos wiederholt werden;
es sind keine Daten verloren gegangen.

Nächstes Update: bis 10:45 Uhr oder früher, falls sich etwas ändert.

<Name>, Technical Account Manager
```

### 5.2 Ongoing investigation

```text
Subject: [Update 2] API errors affecting shipment creation - Nordwind (DEMO)

Hello <name>,

Status: still investigating, impact unchanged (about 30% of shipment creations).
Progress: we have ruled out your network and credentials. Engineering has narrowed the
issue to one platform component and is testing a fix in a staging environment.
Workaround: retrying failed requests after 60 seconds succeeds in most cases.

Next update: 11:45 CET.

<TAM name>
```

### 5.3 Resolution & RCA summary

```text
Subject: [Resolved] API errors affecting shipment creation - Nordwind (DEMO)

Hello <name>,

The issue is resolved as of 11:20 CET. All shipment requests have succeeded since then,
and we have confirmed this with you on a test shipment.

Summary
- Impact: 09:42-11:20 CET, about 30% of shipment creations failed. No data loss.
- Cause: a configuration change on our side reduced database connection capacity.
- Fix: the change was rolled back and capacity restored.
- Prevention: (1) automated check on this setting before any release,
  (2) earlier alerting on rising error rates, (3) added to our release checklist.

A written root-cause review will follow within 5 business days. I am happy to walk your
team through it in a short call.

<TAM name>
```

---

## 6. After the incident

- [ ] Customer confirmed recovery in writing.
- [ ] Incident ticket contains timeline, request IDs and final cause.
- [ ] RCA sent within 5 business days, reviewed with sponsor.
- [ ] Preventive actions have owners and dates in the engineering tracker.
- [ ] Readiness checker extended if a new failure mode was found.
- [ ] Item added to the next account health review / QBR.
__EOF_RUNBOOKS_TROUBLESHOOTING_AND_ESCALATION_MD__

write_file 'scripts/check_docs.py' <<'__EOF_SCRIPTS_CHECK_DOCS_PY__'
#!/usr/bin/env python3
"""Lightweight documentation checks used in CI (stdlib only).

Checks:
  * required files exist
  * relative Markdown links point to files that exist
  * every ```mermaid block is non-empty and starts with a known diagram type
  * no unfinished-work markers (the words T O D O / F I X M E / T B D) in tracked text files
  * code fences are balanced in every Markdown file

Exit code 0 = all good, 1 = at least one problem.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

REQUIRED_FILES = [
    "README.md",
    "docs/architecture-and-stakeholder-guide.md",
    "docs/api-and-cli-quickstart.md",
    "runbooks/troubleshooting-and-escalation.md",
    "scripts/verify_onboarding.py",
    "tests/test_verify_onboarding.py",
    ".github/workflows/ci.yml",
    "setup-and-push.sh",
]
MERMAID_TYPES = ("flowchart", "graph", "sequenceDiagram", "stateDiagram", "gantt", "journey")
# Built from parts so this file does not flag itself.
MARKERS = re.compile(r"\b(" + "|".join(["TO" + "DO", "FIX" + "ME", "T" + "BD"]) + r")\b")
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)\)")
SCANNED_SUFFIXES = {".md", ".py", ".sh", ".yml", ".yaml", ".json", ".toml", ".txt"}
SKIP_DIRS = {".git", ".venv", "venv", "__pycache__", ".pytest_cache", ".ruff_cache", "reports"}


def iter_files(suffixes: set[str]):
    for path in ROOT.rglob("*"):
        if path.is_file() and path.suffix in suffixes and not (SKIP_DIRS & set(path.parts)):
            yield path


def main() -> int:
    problems: list[str] = []

    for rel in REQUIRED_FILES:
        if not (ROOT / rel).is_file():
            problems.append(f"missing required file: {rel}")

    for md in iter_files({".md"}):
        text = md.read_text(encoding="utf-8")
        rel = md.relative_to(ROOT)
        if text.count("```") % 2:
            problems.append(f"{rel}: unbalanced code fences")
        for target in LINK.findall(text):
            if target.startswith(("http://", "https://", "mailto:", "#")):
                continue
            if not (md.parent / target.split("#")[0]).exists():
                problems.append(f"{rel}: broken relative link -> {target}")
        for block in re.findall(r"```mermaid\n(.*?)```", text, flags=re.S):
            first = block.strip().splitlines()[0] if block.strip() else ""
            if not first.startswith(MERMAID_TYPES):
                problems.append(f"{rel}: mermaid block has unknown/empty diagram type")

    for path in iter_files(SCANNED_SUFFIXES):
        for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if MARKERS.search(line):
                problems.append(f"{path.relative_to(ROOT)}:{lineno}: unfinished-work marker")

    for problem in problems:
        print(f"DOC CHECK FAIL: {problem}")
    print(f"Doc checks: {'FAILED' if problems else 'OK'} ({len(problems)} problem(s))")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
__EOF_SCRIPTS_CHECK_DOCS_PY__

write_file 'scripts/verify_onboarding.py' <<'__EOF_SCRIPTS_VERIFY_ONBOARDING_PY__'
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
__EOF_SCRIPTS_VERIFY_ONBOARDING_PY__

write_file 'tests/test_verify_onboarding.py' <<'__EOF_TESTS_TEST_VERIFY_ONBOARDING_PY__'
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
__EOF_TESTS_TEST_VERIFY_ONBOARDING_PY__

chmod +x "$TARGET_DIR/scripts/verify_onboarding.py" "$TARGET_DIR/scripts/check_docs.py"

# Include this script in the repo so the project can always be regenerated.
if [[ -f "$SCRIPT_PATH" ]] && ! [[ "$SCRIPT_PATH" -ef "$TARGET_DIR/setup-and-push.sh" ]]; then
  cp "$SCRIPT_PATH" "$TARGET_DIR/setup-and-push.sh"
  echo "  wrote setup-and-push.sh"
fi
chmod +x "$TARGET_DIR/setup-and-push.sh" 2>/dev/null || true

# --- 3. Test ------------------------------------------------------------------
cd "$TARGET_DIR"

log "Running unit tests"
python3 -m unittest discover -s tests

log "Running documentation checks"
python3 scripts/check_docs.py

log "Readiness dry-run (healthy simulated customer must be READY)"
python3 scripts/verify_onboarding.py --config config/demo-onboarding.json --quiet

log "Readiness dry-run (broken simulated customer must be NOT READY)"
set +e
python3 scripts/verify_onboarding.py --config config/demo-onboarding-drift.json --quiet
drift_code=$?
set -e
[[ "$drift_code" -eq 1 ]] || die "expected exit code 1 for the drift demo, got $drift_code"

# --- 4. Git -------------------------------------------------------------------
log "Initializing Git repository"
if [[ ! -d .git ]]; then
  git init -q
  git symbolic-ref HEAD refs/heads/main
fi

if ! git config user.name >/dev/null || ! git config user.email >/dev/null; then
  die "Git identity not set. Run:
  git config --global user.name  \"Your Name\"
  git config --global user.email \"you@example.com\"
then re-run with FORCE=1."
fi

git add -A
if git diff --cached --quiet; then
  echo "Nothing new to commit."
else
  git commit -q -m "$COMMIT_MSG"
  echo "Committed: $(git log -1 --pretty='%h %s')"
fi
git branch -M main

# --- 5. Push ------------------------------------------------------------------
if [[ "${SKIP_PUSH:-0}" == "1" ]]; then
  log "SKIP_PUSH=1 set - not pushing. Repository is ready at $TARGET_DIR"
  exit 0
fi

set_origin() {
  if git remote get-url origin >/dev/null 2>&1; then
    git remote set-url origin "$1"
  else
    git remote add origin "$1"
  fi
}

if [[ -n "$REMOTE_URL" ]]; then
  log "Pushing to $REMOTE_URL"
  set_origin "$REMOTE_URL"
  git push -u origin main
elif command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  if gh repo view "$GH_OWNER/$REPO_NAME" >/dev/null 2>&1; then
    log "GitHub repo $GH_OWNER/$REPO_NAME already exists - pushing to it"
    set_origin "https://github.com/$GH_OWNER/$REPO_NAME.git"
    git push -u origin main
  else
    log "Creating $VISIBILITY GitHub repo $GH_OWNER/$REPO_NAME with gh"
    git remote remove origin 2>/dev/null || true
    gh repo create "$GH_OWNER/$REPO_NAME" "--$VISIBILITY" \
      --description "TAM / Solutions Engineering onboarding playbook: stakeholder guide, API/CLI quickstart, runbook, tested readiness checker (simulated demo data)" \
      --source . --remote origin --push
  fi
else
  warn "No remote URL given and GitHub CLI is not authenticated - skipping push."
  cat <<EOF

Next steps:
  1. Create an empty repo: https://github.com/new  (name: $REPO_NAME, no README)
  2. cd "$TARGET_DIR"
  3. git remote add origin https://github.com/$GH_OWNER/$REPO_NAME.git
  4. git push -u origin main
EOF
  exit 0
fi

log "Done: https://github.com/$GH_OWNER/$REPO_NAME"
echo "Check the Actions tab for the first CI run."
