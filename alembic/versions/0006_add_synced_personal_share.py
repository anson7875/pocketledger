"""Add source_group_expense_id to transactions for Synced Personal Share.

Revision ID: 0006_add_synced_personal_share
Revises: 0005_create_settlement_records
Create Date: 2026-12-01 16:20:00.000000

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0006_add_synced_personal_share"
down_revision: str | Sequence[str] | None = "0005_create_settlement_records"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    with op.batch_alter_table("transactions") as batch_op:
        batch_op.add_column(sa.Column("source_group_expense_id", sa.Integer(), nullable=True))
        batch_op.create_foreign_key(
            op.f("fk_transactions_source_group_expense_id_group_expenses"),
            "group_expenses",
            ["source_group_expense_id"],
            ["id"],
            ondelete="CASCADE",
        )
        batch_op.create_index(
            op.f("ix_transactions_source_group_expense_id"),
            ["source_group_expense_id"],
            unique=True,
        )


def downgrade() -> None:
    with op.batch_alter_table("transactions") as batch_op:
        batch_op.drop_index(op.f("ix_transactions_source_group_expense_id"))
        batch_op.drop_constraint(
            op.f("fk_transactions_source_group_expense_id_group_expenses"),
            type_="foreignkey",
        )
        batch_op.drop_column("source_group_expense_id")
