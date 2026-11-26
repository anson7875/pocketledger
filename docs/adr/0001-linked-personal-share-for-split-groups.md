---
status: accepted
---

# Linked Personal Share Between Split Groups and Personal Ledger

We model `Split Group` and `Group Expense` records separately from personal `Transaction` records, and let the owner optionally sync only the `Self Member`'s `Expense Split` into a chosen `Account` as a `Synced Personal Share` that updates or deletes atomically with its source `Group Expense`.

## Considered Options

- **Complete isolation**: Keep split groups and personal bookkeeping totally separate, forcing the owner to manually double-enter their own dining or trip expenses in the personal ledger.
- **Full cash-flow receivables**: Deduct the full fronted amount from the paying `Account` immediately and track peer debts as receivable balances until repaid, which distorts simple monthly spending tracking and adds significant Phase 1 ledger complexity.

## Consequences

Monthly spending summaries accurately reflect the owner's actual consumption (for example, recording only HK$200 of a HK$600 fronted dinner), while `Account` balances reflect the owner's net personal share rather than temporary fronted float.
