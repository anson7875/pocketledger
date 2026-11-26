---
status: accepted
---

# Unified Account Balance Formula and Archive-Only Protection

Every `Account` computes its balance uniformly as `initial_balance + inflows - outflows` across all four types (`Cash`, `Bank`, `E-Wallet`, `Credit Card`), so Credit Card spending naturally produces a negative balance (amount owed) that is cleared by recording a `Transfer` from `Bank` to `Credit Card`. Any `Account` or `Category` referenced by existing `Transaction` records cannot be hard-deleted and is archived instead.

## Considered Options

- **Separate positive-liability balance model for Credit Cards**: Introduces sign-flipping special cases across transfers, summaries, and UI displays.
- **Cascade delete or nullify foreign keys**: Corrupts historical transactions and monthly reporting totals.

## Consequences

Balance calculations follow one uniform invariant across all account types, and historical ledger data stays intact without accidental data loss.
