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
