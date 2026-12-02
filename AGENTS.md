# PocketLedger

A local-first, privacy-by-design personal finance and expense-splitting Mobile-first PWA built with Python (Python 3.11+, FastAPI, SQLAlchemy, SQLite, Alembic, Jinja2, HTMX, Tailwind CSS).

## Project Guardrails

- **Privacy by design**: Never persist raw uploaded receipt images or financial source files to disk; parse in memory and discard immediately; strip or mask PII (partial card numbers, Octopus numbers, phone numbers, holder names) during ingestion; never send user financial data or receipt images to external third-party clouds.
- **Monetary precision**: Always use `decimal.Decimal` (never `float`) for currency amounts, splits, balances, and exchange rate calculations.

## Agent skills

### Issue tracker

Issues and specs are tracked in GitHub Issues (`anson7875/pocketledger`) via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default canonical triage labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context layout (`GLOSSARY.md` and `docs/adr/` at the repo root). See `docs/agents/domain.md`.
