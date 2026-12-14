# 0008. Multi-Currency Split Groups with Frozen FX Snapshots

Date: 2026-12-14
Status: Accepted

## Context

When traveling or coordinating shared purchases across regions, a single Split Group frequently accumulates expenses paid in different currencies (e.g., pre-trip flight tickets paid in `HKD`, restaurant meals in `JPY`, eSIM or roaming add-ons billed in `USD`). Recording every expense purely in `split_groups.currency` forces users to manually convert bills beforehand and loses the original receipt currency, while converting dynamically at settlement time causes historical balances to drift whenever exchange rates change or when a credit card issuer bills a different settlement total after FX spread and fees.

## Decision

1. **Frozen Expense-Level FX Snapshot (`fx_rate`, `group_amount`)**:
   - `group_expenses.total_amount` and `group_expenses.currency` represent the expense amount in the **original payment currency** (e.g., `JPY 12000.00`).
   - `group_expenses.fx_rate` (`RateDecimalString`, 6-decimal `Decimal`, default `1.000000`) freezes `1 group_expenses.currency = fx_rate split_groups.currency`.
   - `group_expenses.group_amount` (`DecimalString`, 2-decimal `Decimal`) freezes the settlement total in `split_groups.currency` (`HKD`), backfilled to `total_amount` for all existing same-currency rows.
2. **Auto-Resolution with Manual Rate or Bank-Billed Override**:
   - When `expense.currency != group.currency` and the caller provides neither `fx_rate` nor `group_amount`, the service resolves the snapshot rate for `occurred_on` from the local `exchange_rates` table (ADR-0006).
   - If the user supplies an explicit `group_amount` (e.g., the exact `HKD` charge posted on a credit card statement), that override takes precedence over `fx_rate` so the payer does not absorb FX spread losses, and the effective `fx_rate` is derived via 6-decimal `ROUND_HALF_UP` quantization (`group_amount / total_amount`).
3. **Single-Currency Ledger Settlement + Optional Original-Currency Splits**:
   - `expense_splits.share_amount` is always stored in `split_groups.currency`, guaranteeing `sum(share_amount) == group_amount` via ADR-0002 rounding and payer remainder absorption. Consequently, `Net Balance`, `Settlement Plan` (minimal transfers), and `Settlement Records` remain single-currency in `split_groups.currency`.
   - `expense_splits.original_share_amount` (nullable `DecimalString`) preserves each participant's split in the original expense currency whenever `expense.currency != group.currency` (`None` when same currency).
   - For cross-currency `exact` mode, participants specify exact amounts summing to `total_amount` in `expense.currency`; `group_splits` are converted proportionally (`RoundingMode`-aware) over `group_amount`, keeping any zero-share (`0.00`) participants at `0.00` in both currencies.
4. **Synced Personal Share (`[分帳]`) Alignment**:
   - Linked personal `Transaction` rows (`source_group_expense_id`) record `self_share` in `split_groups.currency` (matching `share_amount`) and freeze `Transaction.fx_rate` / `Transaction.base_amount` against the user's personal `base_currency`, preventing double conversion when an expense currency differs from `group.currency`.
5. **Backward-Compatible `schema_version = 1` JSON Backup**:
   - Exported `group_expenses` include `fx_rate` and `group_amount`; `expense_splits` include `original_share_amount`.
   - Restoring legacy v1 backups lacking those fields safely defaults `fx_rate = 1.000000`, `group_amount = total_amount`, and `original_share_amount = null`.

## Consequences

- Existing single-currency Split Groups (`expense.currency == group.currency`) behave identically to prior releases with zero balance shift (`fx_rate = 1.000000`, `group_amount = total_amount`, `original_share_amount = null`).
- Cross-language parity between Python (`decimal.Decimal`) and Dart (`package:decimal`) is enforced by shared golden vectors in `shared/test_vectors/multi_currency_splitting.json`.
- Dual-database upgrades (`Alembic 0010` and `Drift schemaVersion = 3`) migrate and backfill existing expenses without data loss.
