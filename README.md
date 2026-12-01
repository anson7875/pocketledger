# PocketLedger

A local-first, privacy-by-design personal finance and expense-splitting Mobile-first PWA built with Python.

## Privacy & Offline-First by Design

- **100% local-first / self-hosted**: All parsing, calculations, and storage run on your own machine or local network server with SQLite — no financial data is sent to third-party clouds or external AI services.
- **Zero-CDN local PWA assets**: Compiled Tailwind CSS (`/static/css/app.css`), vendored HTMX (`/static/js/htmx.min.js`), pull-to-refresh script (`/static/js/pull-to-refresh.js`), PWA manifest (`/manifest.json`), and app icon (`/static/icons/icon.svg`) are bundled and served locally with zero external runtime requests.
- **Monetary precision**: Every currency amount, split calculation, balance, and settlement uses `decimal.Decimal` (never `float`).
- **Synthetic demo data**: Sample fixtures and the one-click Demo reset populate synthetic Traditional Chinese Hong Kong records only.

## Tech Stack

- **Language**: Python 3.11+ (`Decimal` precision across domain, schemas, and storage)
- **Backend**: FastAPI, SQLAlchemy 2.x, SQLite, Alembic, Pydantic Settings
- **Mobile-first PWA UI**: Jinja2, HTMX (vendored locally), Tailwind CSS (compiled locally)
- **Quality & Delivery**: `uv`, `ruff`, `mypy --strict`, `pytest`, Docker, GitHub Actions CI

## Phase 1 Features (Implemented)

- **Accounts & Categories (`帳戶`)**: Track `Cash`, `Bank`, `E-Wallet`, and `Credit Card` accounts (`initial_balance + inflows - outflows`), manage custom Expense/Income categories, and archive referenced items instead of breaking historical records.
- **Personal Bookkeeping & Quick Entry (`總覽` / `交易` / `+`)**: Record `Expense`, `Income`, and `Transfer` transactions via structured forms or single-line shorthand (`晚餐 240 #餐飲 @<帳戶>`, `+薪水 26500 #薪資`), filter by month/type/category/account, and inspect `Monthly Overview` totals and category breakdown bars.
- **Multi-Person Expense Splitting (`分帳`)**: Create `Split Group`s, record `Group Expense`s in `Equal`, `Exact`, or `Shares` mode with whole-dollar default rounding (and optional `0.01` precision), view minimum-transfer `Settlement Plan`s with one-tap copyable Traditional Chinese summaries, and log `Settlement Record`s.
- **Bi-directional Synced Personal Share**: Optionally sync `Self Member`'s share from any `Group Expense` into a personal `Expense` `Transaction` (updated and deleted atomically with the source group expense).
- **Synthetic HK Demo Reset**: Populate realistic Hong Kong Traditional Chinese demo accounts, transactions, split group expenses, synced shares, and settlement records via CLI or the `帳戶` settings card behind a confirmation guard.

## Quickstart (Local Setup)

### Prerequisites

- Python 3.11+
- [`uv`](https://docs.astral.sh/uv/)
- Node.js + npm (only required when modifying Tailwind classes and rebuilding `app.css`)

### 1. Install Dependencies & Apply Migrations

```bash
uv sync
uv run alembic upgrade head
```

If you edit Jinja2 HTML templates with new Tailwind utility classes, rebuild the local stylesheet:

```bash
npm install
npm run build:css
```

### 2. Run the App Locally

```bash
uv run uvicorn --app-dir src pocketledger.main:app --host 127.0.0.1 --port 8000 --reload
```

Open `http://127.0.0.1:8000/` in your browser (or mobile DevTools / mobile browser on the same LAN to install as a home-screen PWA). Interactive REST API documentation is available at `http://127.0.0.1:8000/docs`.

Default configuration runs with `DATABASE_URL=sqlite:///./data/pocketledger.db` and `DEFAULT_CURRENCY=HKD` (gitignored local `./data/` directory).

## Alembic Migration Workflow

Apply all migrations up to `head`:

```bash
uv run alembic upgrade head
```

Check current revision or create a new migration revision:

```bash
uv run alembic current
uv run alembic revision -m "describe_change"
```

## Loading / Resetting Synthetic Demo Data

You can populate a complete Hong Kong Traditional Chinese demo dataset (`Cash`, `Bank`, `E-Wallet`, `Credit Card` accounts, personal `Expense`/`Income`/`Transfer` transactions, and a `Split Group` with `Synced Personal Share` and a `Settlement Record`) from either the PWA UI or the CLI.

- **PWA UI**: Open `/accounts` (`帳戶`), scroll to **Demo 假資料與本地重置**, check the confirmation box, and click **載入／重置 Demo 假資料**.
- **REST API**: `POST /api/v1/demo/reset` with JSON body `{"confirm": true}`.
- **CLI** (prompts for confirmation unless `--yes` is passed):

PowerShell (Windows):

```powershell
$env:PYTHONPATH = "src"
uv run python -m pocketledger.cli demo-reset
```

macOS / Linux:

```bash
PYTHONPATH=src uv run python -m pocketledger.cli demo-reset
```

Use `--yes` for non-interactive scripts or `--database-url sqlite:///./data/demo.db` to target a separate database file.

## Docker Usage

Build and run PocketLedger in Docker with persistent SQLite storage mounted at `/app/data`:

```bash
docker build -t pocketledger:local .
docker run --rm -p 8000:8000 -v pocketledger_data:/app/data pocketledger:local
```

The container entrypoint automatically runs `uv run --no-sync alembic upgrade head` before starting `uvicorn`, and exposes `/api/v1/health` for health checks.

## Offline PWA Verification & Quality Checks

Run the full verification suite locally:

```bash
uv run ruff format --check .
uv run ruff check .
uv run mypy src tests
uv run pytest -v
```

`tests/test_pwa_shell.py` and `tests/test_demo_and_offline_verification.py` assert that every HTML view (`/`, `/transactions`, `/groups`, `/groups/{id}`, `/accounts`, `/partials/quick-entry-modal`), `manifest.json`, and local static asset serves cleanly with HTTP 200 and zero external `http://` or `https://` CDN dependencies.

## Roadmap (Upcoming Phases)

### Phase 2: Privacy-First Statement Import & Subscription Detection
- Plugin-based parser architecture for bank/credit card CSV & PDF statements
- Idempotent transaction fingerprint deduplication (safe re-imports)
- Sensitive field masking and zero raw file persistence
- Custom rule engine for auto-categorization and recurring subscription detection

### Phase 3: Multi-Currency & Budget Analytics
- Multi-currency transactions powered by public exchange rate APIs (cached + historical rate snapshots)
- Monthly budget tracking, overspend alerts, and net-worth trends
