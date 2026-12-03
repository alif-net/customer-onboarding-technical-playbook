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
