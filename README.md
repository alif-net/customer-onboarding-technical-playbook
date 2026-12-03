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
