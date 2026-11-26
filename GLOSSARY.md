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
