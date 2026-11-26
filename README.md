# PocketLedger

A local-first, privacy-by-design personal finance and expense-splitting Mobile-first PWA built with Python.

## Privacy by Design

- **100% local-first / self-hosted**: All parsing, categorization, and storage run on your own machine or server — no financial data is sent to third-party clouds or external AI services.
- **Minimal retention & PII masking**: Bank/credit card statement parsers strip sensitive fields (such as full card numbers, account numbers, and account holder names) during ingestion.
- **In-memory statement parsing**: Uploaded CSV/PDF statements are parsed in memory and discarded immediately after ingestion without persisting raw statement files to disk.
- **Synthetic demo data**: Sample fixtures and seed datasets use synthetic transactions only.

## Planned Tech Stack

- **Language**: Python 3.11+ (`Decimal` for all monetary arithmetic)
- **Backend**: FastAPI, SQLAlchemy, SQLite, Alembic
- **Mobile-first PWA UI**: Jinja2, HTMX, Tailwind CSS
- **Quality & Tooling**: `pytest`, `ruff`, static type checking (`mypy` / `pyright`), Docker, GitHub Actions CI

## Roadmap

### Phase 1: Core Bookkeeping & Expense Splitting
- Mobile-first single-hand quick entry (form + quick text syntax such as `晚餐 240 #餐飲`)
- Accounts, categories, and monthly income/expense overview
- Multi-person expense-splitting groups with minimum-transfer settlement algorithm
- Complete Python engineering foundation (FastAPI, SQLAlchemy + SQLite + Alembic, PWA UI, `Decimal` precision, `pytest`, `ruff`, type checking, Docker, GitHub Actions CI)

### Phase 2: Privacy-First Statement Import & Subscription Detection
- Plugin-based parser architecture for bank/credit card CSV & PDF statements
- Idempotent transaction fingerprint deduplication (safe re-imports)
- Sensitive field masking and zero raw file persistence
- Custom rule engine for auto-categorization and recurring subscription detection

### Phase 3: Multi-Currency & Budget Analytics
- Multi-currency transactions powered by public exchange rate APIs (cached + historical rate snapshots)
- Monthly budget tracking, overspend alerts, and net-worth trends
