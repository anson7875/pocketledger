# 0006. Multi-Currency Exchange Rate Snapshots and Local Analytics

Date: 2026-12-02
Status: Accepted

## Context

Phase 3 adds multi-currency Accounts and cross-currency Transfers alongside Net Worth history, multi-month spending comparisons, and exportable Annual Summaries. PocketLedger must remain strictly `decimal.Decimal`-exact, fully functional offline without external runtime dependencies, and privacy-preserving.

## Decision

1. **6-Decimal `Decimal` FX Rate Storage**: Persist exchange rates (`1 from_currency = rate to_currency`) in a local `exchange_rates` table using a dedicated `RateDecimalString` column type quantized to `0.000001` (`ROUND_HALF_UP`). Never store or compute rates with binary `float`.
2. **Frozen Transaction-Level FX Snapshots**: Add `fx_rate`, `base_amount` (nullable, quantized Base Currency value), and `to_amount` (nullable, destination-currency amount for cross-currency Transfers) directly on `transactions`. Once recorded, historical transactions keep their execution-time Base Currency value even if cached exchange rates update later.
3. **Offline-First Caching with Optional Privacy-Safe Public Refresh**: Seed sensible offline default rates for supported currencies relative to `HKD` on startup, allow full manual overrides (`PUT /api/v1/fx-rates`), and support on-demand refresh from a public unauthenticated FX endpoint passing only the base currency ISO code (zero user balances, transactions, or account identifiers ever leave the device).
4. **Local Zero-CDN Analytics & Exports**: Render Net Worth curves and multi-month bar charts using pure server-side inline SVG, and export Annual Summaries directly in memory to CSV or JSON without third-party analytics libraries or cloud storage.

## Consequences

- Existing single-currency (`HKD`) accounts and tests continue working seamlessly with default `fx_rate=1.000000` and nullable `base_amount`/`to_amount`.
- All FX rate refreshes are pluggable behind `FxRateFetcher` so CI and tests remain 100% deterministic offline.
