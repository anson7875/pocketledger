# PocketLedger

A local-first, privacy-by-design personal finance and expense-splitting suite built with a **Python Mobile-first PWA** and a **standalone Flutter Android App** (`mobile/`), plus an optional zero-knowledge **E2EE Cloudflare Worker** share backend (`share_worker/`).

## Privacy & Offline-First by Design

- **100% local-first / self-hosted**: All parsing, calculations, and storage run on your own machine or local network server with SQLite — no financial data is sent to third-party clouds or external AI services.
- **Zero-CDN local PWA assets**: Compiled Tailwind CSS (`/static/css/app.css`), vendored HTMX (`/static/js/htmx.min.js`), pull-to-refresh script (`/static/js/pull-to-refresh.js`), PWA manifest (`/manifest.json`), and app icon (`/static/icons/icon.svg`) are bundled and served locally with zero external runtime requests.
- **Monetary precision**: Every currency amount, split calculation, balance, and settlement uses `decimal.Decimal` (never `float`).
- **Synthetic demo data**: Sample fixtures and the one-click Demo reset populate synthetic Traditional Chinese Hong Kong records only.

## Tech Stack

- **Desktop / Self-Hosted PWA (`src/`)**: Python 3.11+ (`Decimal` precision), FastAPI, SQLAlchemy 2.x, SQLite, Alembic, Jinja2, vendored HTMX, compiled Tailwind CSS, RapidOCR
- **Standalone Mobile App (`mobile/`)**: Flutter / Dart (`decimal.Decimal` monetary precision), Drift SQLite, Riverpod, GoRouter, Phosphor Duotone icons, ONNX Runtime (PP-OCRv4), CameraX / ZXing QR scanner
- **E2EE Split-Group Share Backend (`share_worker/`)**: Cloudflare Workers + D1 SQLite, Web Crypto AES-256-GCM viewer (`#k=` fragment key)
- **Quality & Delivery**: `uv`, `ruff`, `mypy --strict`, `pytest`, `flutter test`, `vitest`, Docker, GitHub Actions CI

## Mobile App (Flutter Android — `mobile/`)

PocketLedger includes an offline-capable Flutter Android application (Android APK built automatically via Mobile CI; iOS source scaffolding is also present under `mobile/ios/` for future manual builds) designed for zero-typing everyday bookkeeping alongside full compatibility with the Python PWA.

<p align="center">
  <img src="docs/images/mobile-quick-entry.png" alt="PocketLedger Mobile — Icon-First Quick Entry" width="300" />
</p>

- **Icon-First Quick Entry (`+`) & Symmetrical Bottom Bar**: The bottom bar places watch/read views on the left (`總覽` / `交易` / `分析`), the centered `+` Quick Entry button in the middle, and action tabs on the right (`收據` / `分帳` / `帳戶`). Inside Quick Entry, tap a Phosphor Duotone category icon tile (with Light/Dark pastel Tailwind palettes), optionally enter an item name, calculate directly with the integrated `Decimal` `+`/`-` numeric keypad, and save in 2–3 taps — with a top-right toggle for single-line text shorthand (`晚餐 240 #餐飲`), while receipt scanning has its own dedicated `收據` bottom tab.
- **On-Device Offline Receipt OCR (`PP-OCRv4`)**: Runs Traditional Chinese, Simplified Chinese, Japanese, Korean, and European/English OCR strictly in memory via ONNX Runtime without persisting raw receipt images or sending financial data to third-party clouds. Auto-detects 11 ISO currencies (`HKD`, `JPY`, `TWD`, `CNY`, `USD`, `EUR`, `GBP`, `KRW`, `SGD`, `AUD`, `CAD`), handles multi-country formats (EU decimal commas, Dutch/German/Japanese/US layouts, unit-price sub-lines), auto-converts foreign totals to your base/account currency via `Decimal` FX rates, displays an amber warning banner when totals fall back to item-sum estimation, recalculates totals live as item checkboxes are toggled, and hands off scanned foreign expenses directly into Multi-Currency Split Groups.
- **Privacy Shield & Biometric App Lock**: Toggle an inline eye button beside headline summary totals (`總資產淨值` / `本月支出` / `本月收入`) to hide sensitive balances on screen (`總餘額` / `Accounts` / `Analytics`), enable **Hide Amounts on Launch**, and protect app access with on-device Fingerprint / FaceID (`BiometricPrompt`, configurable grace period), a background privacy blur/shield overlay, and Android `FLAG_SECURE` screenshot protection.
- **Standalone Drift SQLite & v1 JSON Interoperability**: Local 12-table encrypted-free Drift database (schema `v3`) supporting Expense/Income/Transfer bookkeeping, Multi-Currency Split Groups, Monthly Budget alerts, Recurring rules, Analytics/CSV export, and full bidirectional v1 JSON Backup/Restore with the Python PWA.
- **Multi-Currency Accounts & FX Calculator**: Track 11 ISO currencies with 6-decimal `Decimal` FX snapshots (`Coinbase` / `Open ER-API` / offline cache fallback) and a real-time multi-currency converter (`匯率計算機`).
- **Zero-Knowledge E2EE Read-Only Split Links (`分帳`)**: Share multi-currency travel & group splits with friends via QR code, `pocketledger://share` deep links, or a zero-CDN web viewer backed by Cloudflare Workers + D1 (`share_worker/`). Data is AES-256-GCM encrypted on-device before upload while the decryption key stays strictly in the URL `#k=` fragment (see [ADR-0007](docs/adr/0007-e2ee-read-only-shared-split-links.md), [ADR-0008](docs/adr/0008-multi-currency-split-groups.md), and [share_worker/README.md](share_worker/README.md)).
- **Release Polish**: Demo data loader is automatically hidden in Release builds (`kReleaseMode`), and split-per-ABI builds keep APK size lean with tree-shaken icon fonts.

### Android Installation (`Android 7.0+` / `minSdk 24`)

#### Option 1: Download Pre-built APK from GitHub Actions (No Flutter Required)

1. Open [Mobile CI workflow runs](https://github.com/anson7875/pocketledger/actions/workflows/mobile-ci.yml) (sign in to GitHub to download workflow artifacts) and select the latest green run on `main`.
2. Scroll down to **Artifacts** and download **`pocketledger-android-release-apk`**.
3. Unzip the archive to get `app-release.apk`, then transfer it to your Android phone (USB cable, Quick Share, or cloud drive).
4. Tap `app-release.apk` on your phone to install it. When Android prompts for security permission, enable **Install unknown apps** (`允許安裝未知來源應用程式`) for your file manager/browser.

#### Option 2: Build & Install from Source (Developers)

Prerequisites: **Flutter SDK (stable)**, **JDK 17**, and **Android SDK** (Android Studio or Android command-line tools).

1. Build the release APKs:

   ```bash
   cd mobile
   flutter pub get
   flutter build apk --release --split-per-abi
   ```

   This outputs ABI-specific APKs under `mobile/build/app/outputs/flutter-apk/`:
   - `app-arm64-v8a-release.apk` — **most modern 64-bit Android phones** (recommended, smallest download)
   - `app-armeabi-v7a-release.apk` — older 32-bit Android devices
   - `app-x86_64-release.apk` — x86_64 Android emulators

   *(Or run `flutter build apk --release` to produce a single universal `app-release.apk`.)*

2. Install onto a real Android phone (choose any method):
   - **USB File Transfer (MTP)**: Copy `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` to your phone and tap it to install.
   - **ADB (`adb install`)**: Enable **USB Debugging** in Developer Options, connect via USB, and run:
     ```bash
     adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
     ```
   - **Direct run on connected device / emulator**:
     ```bash
     flutter run --release
     ```

#### Important Notes

- **Switching APK Sources & Backup**: GitHub Actions builds and local builds currently sign with different per-machine debug keys. Before switching from a CI APK to a local APK (or vice versa), export a v1 JSON backup inside the app (**帳戶 → 本地備份與還原**), uninstall the existing app, install the new APK, and restore your JSON backup.
- **Windows Non-ASCII Path Issue**: Android NDK / Gradle / Dart toolchain steps can fail when the repo path contains non-ASCII characters (for example OneDrive `文件`). Clone into a pure ASCII path such as `C:\dev\pocketledger` (or map one temporarily with `subst`) before running `flutter build apk`.

#### Developer Checks

```bash
cd mobile
flutter pub get
flutter analyze
flutter test
```

See [mobile/README.md](mobile/README.md) for the standalone mobile guide and [docs/mobile-roadmap.md](docs/mobile-roadmap.md) for the milestone architecture (`M0`–`M5`).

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

- **Multi-Currency Accounts & Dual-Source FX Snapshots (`/accounts` & `/fx-calculator`)**: Create `Cash`, `Bank`, `E-Wallet`, or `Credit Card` accounts across 11 supported ISO currencies (`HKD`, `USD`, `JPY`, `CNY`, `TWD`, `GBP`, `EUR`, `SGD`, `AUD`, `CAD`, `KRW`) with exact 6-decimal `Decimal` FX rate snapshots stored locally in SQLite (`exchange_rates`) and privacy-safe public rate refreshes (Coinbase primary + Open ER-API fallback + offline seed defaults) triggered automatically on page refresh and pull-to-refresh.
- **Cross-Currency Account Transfers (`/accounts` & `+` Modal)**: Transfer funds cleanly between same-currency or foreign-currency accounts from the dedicated `/accounts` transfer panel or the 3-tab Quick Entry modal (`快速輸入` / `表單輸入` / `帳戶轉帳`) with automatic base-rate calculation and explicit bank-rate override (`to_amount`).
- **Frozen Base-Currency Overview & Local Category Icons**: Transactions snapshot `fx_rate` and `base_amount` at entry time so historical `Monthly Overview` totals and `Monthly Budget` tracking never drift when FX rates move, accompanied by local Zero-CDN Lucide SVG category and transfer icons.
- **Net-Worth Trends, Multi-Month Comparisons & Annual Export (`/analytics`)**: Dedicated mobile-first `/analytics` page accessible from `本月總覽` featuring current Net Worth (`Assets - Liabilities`) broken down by currency, Zero-CDN inline SVG Net Worth area/line charts (`6` or `12` months), multi-month Income vs Expense bar charts (excluding transfers), full-year savings metrics & category spending breakdown, and one-tap UTF-8 BOM CSV and JSON Annual Summary downloads.

## Phase 4 Features (Implemented)

- **One-Tap Privacy Hide Amounts Mode (`#29`)**: Inline eye toggle placed beside headline summary totals across the Python PWA (`/`, `/transactions`, `/accounts`, `/analytics`) and Flutter Mobile App (`總覽`, `帳目`, `分析`) with optional launch-on-hide preference while leaving individual transaction lines clearly readable for daily verification.
- **Mobile Biometric Lock & Background Privacy Shield (`#30`)**: Optional Fingerprint / FaceID app unlock on launch and resume (`BiometricPrompt`) with configurable timeout grace period (`立即` / `30s` / `1m` / `5m`), background app-switcher privacy overlay, and Android `FLAG_SECURE` screen-capture protection configured in **帳戶 → 隱私與安全**.
- **Multi-Currency Split Groups & E2EE Viewer Upgrade (`#31`, `#32`)**: Record `Group Expense`s in any of the 11 supported ISO currencies inside travel or shared split groups, automatically resolve FX rates against the group settlement currency with optional explicit override (`ADR-0008`, Alembic `0010` / Drift `v3`, full v1 JSON backup interop), preserve synced personal shares with multi-currency details, and render dual-currency badges cleanly in the Cloudflare Worker E2EE web viewer (`share_worker/`).
- **Multi-Currency Foreign Receipt OCR, Auto-FX HKD Conversion & Split Group Handoff (`#36`)**: Automatically detect foreign currencies (`JPY`, `TWD`, `CNY`, `USD`, `EUR`, `GBP`, `KRW`, `SGD`, `AUD`, `CAD`, `HKD`) and country-specific formats from receipt photos/text across both Python PWA and Flutter Mobile, preview live `Decimal` / `BigInt` HKD equivalents, auto-convert to account currency on confirmation (preserving the original foreign amount in `note`), warn when totals fall back to item-sum estimation, recalculate totals live on item checkbox toggles, and hand off foreign receipts directly into pre-filled Split Group Expense forms.

## UI/UX & FX Calculator Enhancements (Implemented)

- **Vibrant Modern Bento Fintech UI + Light/Dark Theme Toggle**: Full dual-theme support (Light Bento Fintech & Dark Sleek Neo-Bank) with `darkMode: 'class'`, synchronous anti-FOUC `localStorage` persistence (`pocketledger-theme`), strict `tabular-nums` monetary alignment, zero visible app branding in the UI header, and ETag-revalidated local static assets (`Cache-Control: no-cache`).
- **Real-Time Multi-Currency FX Calculator (`匯率計算機` / `/fx-calculator`)**: Enter an amount using the native mobile decimal keyboard (`inputmode="decimal"`) or desktop physical keyboard to convert instantaneously across all 11 supported currencies using `decimal.Decimal` precision, tap any target currency row to switch the source currency, and auto-refresh live FX rates on page load/refresh with safe offline cache fallback (accessible from the top currency pill, `帳戶`, and the `+` Quick Entry modal).

## 0 到 100 完整安裝與啟動教學（Quickstart: From Zero to Running）

> Assume **Python 3.11+** and **Git** are already installed on your machine. Everything below walks you through installing `uv`, setting up dependencies, migrating SQLite, and launching the app on your PC and phone.

### Step 0: Verify Python 3.11+ & Git

Open PowerShell (Windows) or Terminal (macOS / Linux) and confirm:

```bash
python --version   # Expect Python 3.11.x or newer (Windows may also use `py --version`)
git --version      # Expect git 2.x
```

### Step 1: Install `uv` (Python Package & Environment Manager)

If you do not have `uv` installed yet, choose your OS below:

- **Windows (PowerShell — Official Installer, Recommended)**:

  ```powershell
  powershell -ExecutionPolicy ByPass -c "irm https://astral.sh/uv/install.ps1 | iex"
  ```

  *(Alternative on Windows: `winget install --id=astral-sh.uv -e` or `pip install uv`)*

- **macOS / Linux**:

  ```bash
  curl -LsSf https://astral.sh/uv/install.sh | sh
  ```

  *(Alternative on macOS with Homebrew: `brew install uv`)*

**Important**: Close and **reopen your terminal** after installing `uv` so `PATH` reloads, then verify:

```bash
uv --version
```

### Step 2: Clone the Repository to Desktop

Switch to your **Desktop** first so you can always find the `pocketledger` folder easily:

- **Windows (CMD)**:

  ```cmd
  cd /d "%USERPROFILE%\Desktop"
  git clone https://github.com/anson7875/pocketledger.git
  cd pocketledger
  ```

- **Windows (PowerShell)**:

  ```powershell
  cd "$HOME\Desktop"
  git clone https://github.com/anson7875/pocketledger.git
  cd pocketledger
  ```

- **macOS / Linux**:

  ```bash
  cd ~/Desktop
  git clone https://github.com/anson7875/pocketledger.git
  cd pocketledger
  ```

> **Tips:**
> - `pocketledger` will now be located directly on your Desktop (if your Windows Desktop is synced to OneDrive and `%USERPROFILE%\Desktop` does not exist, use `cd /d "%OneDrive%\Desktop"` or any folder you prefer).
> - Next time you reopen a terminal to start the app, enter the folder first: `cd /d "%USERPROFILE%\Desktop\pocketledger"` (CMD), `cd "$HOME\Desktop\pocketledger"` (PowerShell), or `cd ~/Desktop/pocketledger` (macOS/Linux).

### Step 3: Install Python Dependencies

`uv` will automatically create a local `.venv` and install all exact dependencies from `uv.lock`:

```bash
uv sync
```

### Step 4: Initialize the Local SQLite Database (Alembic Migrations)

Apply all database migrations up to `head` (creates `./data/pocketledger.db` by default):

```bash
uv run alembic upgrade head
```

### Step 5: Run the App Locally on PC

```bash
uv run uvicorn --app-dir src pocketledger.main:app --host 127.0.0.1 --port 8000 --reload
```

Open `http://127.0.0.1:8000/` in your browser. Interactive REST API documentation is available at `http://127.0.0.1:8000/docs`.

### Step 6: Use on Your Phone (Same Wi-Fi LAN & PWA Install)

1. Start the server bound to all network interfaces:

   ```bash
   uv run uvicorn --app-dir src pocketledger.main:app --host 0.0.0.0 --port 8000
   ```

2. Find your PC's LAN IP:
   - Windows: run `ipconfig` and look for IPv4 Address (e.g. `192.168.1.x`). Allow port `8000` on Private networks if Windows Firewall prompts.
   - macOS / Linux: run `ifconfig` or `ip addr` to find your local Wi-Fi IP.
3. Open `http://<YOUR_LAN_IP>:8000/` in Safari (iOS) or Chrome (Android) — you can tap **Share → Add to Home Screen** (or **Install App**) to run it like a native Mobile PWA.

### Step 7 (Optional): Load Demo Data

To explore the app with realistic Hong Kong Traditional Chinese sample records, open `/settings` (`設定`) → **Demo 假資料與恢復預設** → check the confirmation box → click **載入／重置 Demo 假資料** (or use the CLI commands below).

### Step 8 (Optional — Frontend Developers Only): Rebuild Tailwind CSS

Regular users **do not need Node.js**, because compiled `src/pocketledger/static/css/app.css` is already committed. Only if you modify Tailwind classes in Jinja2 templates:

```bash
npm install
npm run build:css
```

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

`tests/test_pwa_shell.py`, `tests/test_privacy_mode_pwa.py`, `tests/test_demo_and_offline_verification.py`, `tests/test_phase2_e2e_receipt_offline.py`, `tests/test_phase3_e2e_multi_currency_analytics.py`, and `tests/test_receipts_api_and_pwa.py` assert that every HTML view (`/`, `/transactions`, `/groups`, `/groups/{id}`, `/accounts`, `/settings`, `/analytics`, `/receipts/scan`, `/fx-calculator`, `/partials/quick-entry-modal`), `manifest.json`, and local static asset serves cleanly with HTTP 200 and zero external `http://` or `https://` CDN dependencies, and verify real offline RapidOCR receipt scanning, privacy masking, multi-currency splitting, and Net Worth analytics end-to-end (with companion `vitest` E2EE tests inside `share_worker/`).

## Roadmap Status

Phases 1, 2, 3, and 4 of the Python PWA, the standalone Flutter Mobile App (`mobile/`, Milestones `M0`–`M5` + Icon-First Quick Entry, Biometric Lock, Multi-Currency Split Groups, and Foreign Receipt OCR), and the E2EE Cloudflare Worker share backend (`share_worker/`) are all integrated on `main`. Future enhancements and ideas are tracked in GitHub Issues (`anson7875/pocketledger`).
