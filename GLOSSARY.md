# PocketLedger

A local-first personal finance ledger and multi-person expense-splitting system operated by a single owner.

## Language

### Personal Ledger

**Account**:
A store of money tracked by the owner, categorized as Cash, Bank, E-Wallet, or Credit Card, with a balance derived from its initial balance and recorded movements.
_Avoid_: Wallet, ledger, source

**Category**:
A user-editable classification label assigned to an Expense or Income to organize spending and earnings reports.
_Avoid_: Tag, label, bucket

**Transaction**:
A recorded personal financial movement of type Expense, Income, or Transfer denominated in a currency.
_Avoid_: Entry, record, log

**Transfer**:
A movement of funds between two of the owner's Accounts that changes account balances without affecting monthly income or expense totals.
_Avoid_: Internal payment, balance shift

**Quick Entry**:
A single-line shorthand text expression parsed into an Expense or Income Transaction with optional Category and Account tokens.
_Avoid_: Command line, smart input

**Monthly Overview**:
A calendar-month summary showing total income, total expenses, net cash flow, Category spending breakdown, and recent personal Transactions.
_Avoid_: Dashboard, report

### Expense Splitting

**Split Group**:
A named collection of people tracking shared expenses and balances for an event, trip, or recurring social circle.
_Avoid_: Room, circle, team

**Group Member**:
A named participant within a Split Group who can pay for or share Group Expenses; lightweight and not a login account.
_Avoid_: User, friend account, contact

**Self Member**:
The single built-in Group Member in every Split Group representing the PocketLedger owner, used to identify the owner's personal share.
_Avoid_: Owner user, current user

**Group Expense**:
A shared purchase recorded inside a Split Group, specifying total amount, payer, split mode, and per-member shares.
_Avoid_: Shared transaction, group bill

**Expense Split**:
An individual Group Member's owed portion of a Group Expense; the sum of all Expense Splits always equals the Group Expense total.
_Avoid_: Share item, allocation

**Net Balance**:
The signed amount a Group Member is owed (positive) or owes (negative) within a Split Group after accounting for all Group Expenses and Settlement Records.
_Avoid_: Debt, group balance

**Settlement Plan**:
A minimal list of suggested member-to-member transfers computed to bring every Group Member's Net Balance to zero.
_Avoid_: Payout list, debt graph

**Settlement Record**:
A confirmed repayment logged between two Group Members that reduces their outstanding Net Balances while preserving group history.
_Avoid_: Repayment transaction, mark paid

**Synced Personal Share**:
A personal Expense Transaction optionally generated from a Group Expense for the Self Member's Expense Split and kept synchronized when the Group Expense changes or is deleted.
_Avoid_: Linked expense, mirrored bill

### Receipt Scanning

**Receipt Scan**:
An in-memory offline OCR extraction pass over a user-uploaded receipt image (or pasted receipt text) that yields merchant, date, total amount, line items, and a suggested Category before discarding the source image.
_Avoid_: Upload record, stored photo

**Receipt Line Item**:
An individual parsed product description and optional quantity/subtotal extracted from a receipt for user review before confirmation.
_Avoid_: Raw row, OCR box

**Merchant Category Rule**:
A deterministic keyword-matching rule (built-in or user-defined) mapping a recognized merchant or item keyword to an active Expense Category.
_Avoid_: ML classifier, cloud tagger

**Receipt Fingerprint**:
A deterministic SHA-256 hash derived from normalized merchant, purchase date, total amount, and optional receipt reference number used solely to warn against duplicate scans of the same receipt without storing raw receipt text or images.
_Avoid_: Receipt image hash, tracking token

### Multi-Currency & Analytics

**Base Currency**:
The owner's primary reporting currency (default `HKD`) used to aggregate Monthly Overview totals, budgets, and Net Worth across multi-currency Accounts.
_Avoid_: Home unit, display money

**Exchange Rate Snapshot**:
A dated `Decimal` conversion rate (`1 from_currency = rate to_currency`) cached locally (seeded, manually set, or refreshed on demand) and frozen on each foreign-currency Transaction so historical reports never drift.
_Avoid_: Floating ratio, live quote

**Net Worth**:
Total Assets minus Total Liabilities across active Accounts converted into Base Currency at a given point in time.
_Avoid_: Total wealth, balance sheet total

**Annual Summary**:
A calendar-year aggregation of Base Currency income, expenses, net savings, savings rate, monthly trends, and Category breakdowns exportable locally to CSV or JSON.
_Avoid_: Tax report, statement
