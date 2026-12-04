"""Create exchange_rates table and add transaction FX columns.

Revision ID: 0009_create_exchange_rates_and_tx_fx_columns
Revises: 0008_create_merchant_rules_and_receipt_fingerprints
Create Date: 2026-12-02 16:20:00.000000

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0009_create_exchange_rates_and_tx_fx_columns"
down_revision: str | Sequence[str] | None = "0008_create_merchant_rules_and_receipt_fingerprints"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "exchange_rates",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("from_currency", sa.String(length=3), nullable=False),
        sa.Column("to_currency", sa.String(length=3), nullable=False),
        sa.Column("rate", sa.String(length=32), nullable=False),
        sa.Column("as_of_date", sa.Date(), nullable=False),
        sa.Column("source", sa.String(length=20), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_exchange_rates")),
        sa.UniqueConstraint(
            "from_currency",
            "to_currency",
            "as_of_date",
            name="uq_exchange_rates_pair_date",
        ),
    )
    op.create_index(op.f("ix_exchange_rates_from_currency"), "exchange_rates", ["from_currency"])
    op.create_index(op.f("ix_exchange_rates_to_currency"), "exchange_rates", ["to_currency"])
    op.create_index(op.f("ix_exchange_rates_as_of_date"), "exchange_rates", ["as_of_date"])

    with op.batch_alter_table("transactions") as batch_op:
        batch_op.add_column(
            sa.Column(
                "fx_rate",
                sa.String(length=32),
                nullable=False,
                server_default="1.000000",
            )
        )
        batch_op.add_column(sa.Column("base_amount", sa.String(length=32), nullable=True))
        batch_op.add_column(sa.Column("to_amount", sa.String(length=32), nullable=True))


def downgrade() -> None:
    with op.batch_alter_table("transactions") as batch_op:
        batch_op.drop_column("to_amount")
        batch_op.drop_column("base_amount")
        batch_op.drop_column("fx_rate")

    op.drop_index(op.f("ix_exchange_rates_as_of_date"), table_name="exchange_rates")
    op.drop_index(op.f("ix_exchange_rates_to_currency"), table_name="exchange_rates")
    op.drop_index(op.f("ix_exchange_rates_from_currency"), table_name="exchange_rates")
    op.drop_table("exchange_rates")
