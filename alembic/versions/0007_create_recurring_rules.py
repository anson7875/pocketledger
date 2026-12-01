"""Create recurring_rules table and link transactions.recurring_rule_id.

Revision ID: 0007_create_recurring_rules
Revises: 0006_add_synced_personal_share
Create Date: 2026-12-01 17:00:00.000000

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0007_create_recurring_rules"
down_revision: str | Sequence[str] | None = "0006_add_synced_personal_share"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "recurring_rules",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("name", sa.String(length=120), nullable=False),
        sa.Column("transaction_type", sa.String(length=20), nullable=False),
        sa.Column("account_id", sa.Integer(), nullable=False),
        sa.Column("category_id", sa.Integer(), nullable=False),
        sa.Column("amount", sa.String(length=32), nullable=False),
        sa.Column("currency", sa.String(length=3), nullable=False),
        sa.Column("frequency", sa.String(length=30), nullable=False),
        sa.Column("day_of_month", sa.Integer(), nullable=True),
        sa.Column("weekday", sa.Integer(), nullable=True),
        sa.Column("nth_weekday", sa.Integer(), nullable=True),
        sa.Column("start_on", sa.Date(), nullable=False),
        sa.Column("next_run_on", sa.Date(), nullable=False),
        sa.Column("is_active", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["account_id"],
            ["accounts.id"],
            name=op.f("fk_recurring_rules_account_id_accounts"),
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["category_id"],
            ["categories.id"],
            name=op.f("fk_recurring_rules_category_id_categories"),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_recurring_rules")),
    )
    op.create_index(
        op.f("ix_recurring_rules_account_id"),
        "recurring_rules",
        ["account_id"],
    )
    op.create_index(
        op.f("ix_recurring_rules_category_id"),
        "recurring_rules",
        ["category_id"],
    )
    op.create_index(
        op.f("ix_recurring_rules_next_run_on"),
        "recurring_rules",
        ["next_run_on"],
    )
    op.create_index(
        op.f("ix_recurring_rules_transaction_type"),
        "recurring_rules",
        ["transaction_type"],
    )

    with op.batch_alter_table("transactions") as batch_op:
        batch_op.add_column(sa.Column("recurring_rule_id", sa.Integer(), nullable=True))
        batch_op.create_foreign_key(
            op.f("fk_transactions_recurring_rule_id_recurring_rules"),
            "recurring_rules",
            ["recurring_rule_id"],
            ["id"],
            ondelete="SET NULL",
        )
        batch_op.create_index(
            op.f("ix_transactions_recurring_rule_id"),
            ["recurring_rule_id"],
        )
        batch_op.create_unique_constraint(
            "uq_transactions_recurring_rule_date",
            ["recurring_rule_id", "occurred_on"],
        )


def downgrade() -> None:
    with op.batch_alter_table("transactions") as batch_op:
        batch_op.drop_constraint("uq_transactions_recurring_rule_date", type_="unique")
        batch_op.drop_index(op.f("ix_transactions_recurring_rule_id"))
        batch_op.drop_constraint(
            op.f("fk_transactions_recurring_rule_id_recurring_rules"),
            type_="foreignkey",
        )
        batch_op.drop_column("recurring_rule_id")

    op.drop_index(op.f("ix_recurring_rules_transaction_type"), table_name="recurring_rules")
    op.drop_index(op.f("ix_recurring_rules_next_run_on"), table_name="recurring_rules")
    op.drop_index(op.f("ix_recurring_rules_category_id"), table_name="recurring_rules")
    op.drop_index(op.f("ix_recurring_rules_account_id"), table_name="recurring_rules")
    op.drop_table("recurring_rules")
