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
