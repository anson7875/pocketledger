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

- **Accounts & Recurring Rules (`帳戶`)**: Track `Cash`, `Bank`, `E-Wallet`, and `Credit Card` accounts (`initial_balance + inflows - outflows`) and manage Recurring Income & Expense rules directly without clutter.
- **Personal Bookkeeping, Monthly Budget & Quick Entry (`總覽` / `交易` / `+`)**: Record `Expense`, `Income`, and `Transfer` transactions via structured forms or single-line shorthand (`晚餐 240 #餐飲 @<帳戶>`, `+薪水 26500 #薪資`), track Monthly Budget progress & overspend alerts, and inspect `Monthly Overview` category spending via a Zero-CDN inline SVG donut chart and breakdown bars.
- **Settings (`設定`)**: Dedicated `/settings` page for configuring Monthly Budget, custom Expense/Income Categories (with archive protection), local JSON Backup/Restore, Factory Reset (`clear-all`), and synthetic HK Demo Reset.
- **Multi-Person Expense Splitting (`分帳`)**: Create `Split Group`s, record `Group Expense`s in `Equal`, `Exact`, or `Shares` mode with whole-dollar default rounding (and optional `0.01` precision), view minimum-transfer `Settlement Plan`s with one-tap copyable Traditional Chinese summaries, and log `Settlement Record`s.
- **Bi-directional Synced Personal Share**: Optionally sync `Self Member`'s share from any `Group Expense` into a personal `Expense` `Transaction` (updated and deleted atomically with the source group expense).
- **Recurring Income & Expense Rules (`定期收支`)**: Configure recurring salaries or fixed bills directly when creating an Account or from the `帳戶` panel (`monthly day` with month-end clamping, `monthly Nth weekday` such as the 1st Monday, or `weekly`), automatically materialized idempotently without duplicate entries.
- **Local JSON Backup & Demo/Factory Reset**: Export full JSON backups or restore atomically in memory, reset to a clean empty ledger (`clear-all`), or populate realistic synthetic Hong Kong Traditional Chinese demo records via CLI, API, or the `/settings` (`設定`) page.

## Phase 2 Features (Implemented)

- **100% Offline CPU Receipt Scanning (`掃描收據` / `/receipts/scan`)**: Built-in local `RapidOCR` (Traditional Chinese & English) processes camera captures, uploaded photos, or pasted receipt text strictly in memory with automatic skew correction, section divider detection, and zero disk retention.
- **HK Receipt Parsing & PII Masking**: Automatically extracts merchant names, purchase dates, purchase line items (supporting 3-column quantity/amount rows), and net-payable totals (`實際應付金額` prioritized over `總金額`, with discount reconciliation), while redacting credit card digits, Octopus IDs, auth codes, and store/member phone numbers before preview or storage.
- **Merchant Category Rules & Duplicate Fingerprints (`/settings`)**: Ships with built-in Hong Kong merchant keyword rules (supermarkets, convenience stores, restaurants, transport) plus customizable rules in `/settings` that take priority over defaults, alongside non-blocking SHA-256 `Receipt Fingerprint` duplicate warnings.
- **One-Tap Save or Split Handoff**: Review and adjust scanned fields on a mobile-first screen to confirm directly as a personal `Expense` `Transaction`, or tap to pre-fill a `Split Group` `Group Expense`.

## Phase 3 Features (Implemented)

- **Multi-Currency Accounts & Dual-Source FX Snapshots (`/accounts` & `/settings`)**: Create `Cash`, `Bank`, `E-Wallet`, or `Credit Card` accounts across 11 supported ISO currencies (`HKD`, `USD`, `JPY`, `CNY`, `TWD`, `GBP`, `EUR`, `SGD`, `AUD`, `CAD`, `KRW`) with exact 6-decimal `Decimal` FX rate snapshots stored locally in SQLite (`exchange_rates`), optional on-demand privacy-safe public rate refreshes (Coinbase primary + Open ER-API fallback + offline seed defaults), and manual historical rate overrides.
- **Cross-Currency Account Transfers (`/accounts` & `+` Modal)**: Transfer funds cleanly between same-currency or foreign-currency accounts from the dedicated `/accounts` transfer panel or the 3-tab Quick Entry modal (`快速輸入` / `表單輸入` / `帳戶轉帳`) with automatic base-rate calculation and explicit bank-rate override (`to_amount`).
- **Frozen Base-Currency Overview & Local Category Icons**: Transactions snapshot `fx_rate` and `base_amount` at entry time so historical `Monthly Overview` totals and `Monthly Budget` tracking never drift when FX rates move, accompanied by local Zero-CDN Lucide SVG category and transfer icons.
- **Net-Worth Trends, Multi-Month Comparisons & Annual Export (`/analytics`)**: Dedicated mobile-first `/analytics` page accessible from `本月總覽` featuring current Net Worth (`Assets - Liabilities`) broken down by currency, Zero-CDN inline SVG Net Worth area/line charts (`6` or `12` months), multi-month Income vs Expense bar charts (excluding transfers), full-year savings metrics & category spending breakdown, and one-tap UTF-8 BOM CSV and JSON Annual Summary downloads.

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

Open `http://127.0.0.1:8000/` in your browser. Interactive REST API documentation is available at `http://127.0.0.1:8000/docs`.

#### Testing on Your Phone (Same Wi-Fi LAN)

1. Start the server bound to all interfaces:

```bash
uv run uvicorn --app-dir src pocketledger.main:app --host 0.0.0.0 --port 8000
```

2. Find your PC's LAN IP (`ipconfig` on Windows, look for IPv4 Address like `192.168.x.x`), ensure Windows Firewall allows port `8000` on Private networks, and open `http://<YOUR_LAN_IP>:8000/` on your phone browser.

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

## Loading Demo Data, Factory Reset & Local JSON Backup

- **Local JSON Backup & Restore**:
  - In `/settings` (`設定`), use **本地備份與還原** to download a complete JSON snapshot (`GET /api/v1/backup/export`) or restore from a saved `.json` file (`POST /settings/backup/restore` / `POST /api/v1/backup/restore`, parsed purely in memory and atomically validated before replacing local data, including custom `Merchant Category Rule`s and `Receipt Fingerprint`s).
- **Synthetic HK Demo Data**:
  - Open `/settings` (`設定`), scroll to **Demo 假資料與恢復預設**, check the confirmation box, and click **載入／重置 Demo 假資料** (or call `POST /api/v1/demo/reset` with `{"confirm": true}`).
- **Factory Reset (Empty Ledger + Default Categories)**:
  - Open `/settings` (`設定`), check the confirmation box under **清空所有資料（恢復預設）**, and click **清空所有資料（恢復預設）** (or call `POST /api/v1/demo/clear` with `{"confirm": true}`).
- **CLI** (`demo-reset` or `clear-all`, prompts for confirmation unless `--yes` is passed):

PowerShell (Windows):

```powershell
$env:PYTHONPATH = "src"
uv run python -m pocketledger.cli demo-reset
uv run python -m pocketledger.cli clear-all
```

macOS / Linux:

```bash
PYTHONPATH=src uv run python -m pocketledger.cli demo-reset
PYTHONPATH=src uv run python -m pocketledger.cli clear-all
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

`tests/test_pwa_shell.py`, `tests/test_demo_and_offline_verification.py`, `tests/test_phase2_e2e_receipt_offline.py`, and `tests/test_phase3_e2e_multi_currency_analytics.py` assert that every HTML view (`/`, `/transactions`, `/groups`, `/groups/{id}`, `/accounts`, `/settings`, `/analytics`, `/receipts/scan`, `/partials/quick-entry-modal`), `manifest.json`, and local static asset serves cleanly with HTTP 200 and zero external `http://` or `https://` CDN dependencies, and verify real offline RapidOCR receipt scanning and multi-currency Net Worth analytics end-to-end.

## Roadmap Status

Phases 1, 2, and 3 are complete on `main`. Future enhancements and ideas are tracked in GitHub Issues (`anson7875/pocketledger`).
