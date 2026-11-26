---
status: accepted
---

# Integer-Default Split Rounding with Payer Remainder Absorption

All monetary values use `decimal.Decimal` at 2-decimal precision (`0.01`), and `sum(Expense Splits) == Group Expense total` is an unbreakable invariant. For `Equal` and `Shares` split modes, the default rounding rule rounds each non-payer `Expense Split` up to a whole currency unit (`1`) and assigns the exact remainder (`total - sum(non_payer_shares)`) to the payer (for example, HK$100 split 3 ways yields HK$34 for each friend and HK$32 for the payer). If rounding non-payers up would make the payer's split negative (such as 4 members splitting HK$1), the calculation falls back deterministically to integer largest-remainder distribution; an opt-in `0.01` exact-cent mode remains available per `Group Expense`.

## Considered Options

- **Always split to `0.01`**: Produces `33.34 / 33.33 / 33.33`, which is mathematically tight but awkward for everyday friend repayments.
- **Round every share up**: Produces `34 / 34 / 34 = 102` on HK$100, breaking money conservation and zero-sum `Net Balance`.

## Consequences

Friends receive clean whole-dollar repayment amounts without small change, while strict zero-sum ledger invariants and deterministic unit test assertions remain intact.
