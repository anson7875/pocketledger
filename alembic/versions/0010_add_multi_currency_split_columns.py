"""Add multi-currency split columns to group_expenses and expense_splits.

Revision ID: 0010_add_multi_currency_split_columns
Revises: 0009_create_exchange_rates_and_tx_fx_columns
Create Date: 2026-12-14 14:00:00.000000

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0010_add_multi_currency_split_columns"
down_revision: str | Sequence[str] | None = "0009_create_exchange_rates_and_tx_fx_columns"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    with op.batch_alter_table("group_expenses") as batch_op:
        batch_op.add_column(
            sa.Column(
                "fx_rate",
                sa.String(length=32),
                nullable=False,
                server_default="1.000000",
            )
        )
        batch_op.add_column(sa.Column("group_amount", sa.String(length=32), nullable=True))

    op.execute("UPDATE group_expenses SET group_amount = total_amount WHERE group_amount IS NULL")

    with op.batch_alter_table("expense_splits") as batch_op:
        batch_op.add_column(sa.Column("original_share_amount", sa.String(length=32), nullable=True))


def downgrade() -> None:
    with op.batch_alter_table("expense_splits") as batch_op:
        batch_op.drop_column("original_share_amount")

    with op.batch_alter_table("group_expenses") as batch_op:
        batch_op.drop_column("group_amount")
        batch_op.drop_column("fx_rate")
