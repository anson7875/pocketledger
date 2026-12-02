"""Create merchant_category_rules table and add transactions.receipt_fingerprint.

Revision ID: 0008_create_merchant_rules_and_receipt_fingerprints
Revises: 0007_create_recurring_rules
Create Date: 2026-12-02 14:25:00.000000

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0008_create_merchant_rules_and_receipt_fingerprints"
down_revision: str | Sequence[str] | None = "0007_create_recurring_rules"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "merchant_category_rules",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("keyword", sa.String(length=80), nullable=False),
        sa.Column("category_id", sa.Integer(), nullable=False),
        sa.Column("priority", sa.Integer(), nullable=False),
        sa.Column("is_system", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["category_id"],
            ["categories.id"],
            name=op.f("fk_merchant_category_rules_category_id_categories"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_merchant_category_rules")),
        sa.UniqueConstraint("keyword", name=op.f("uq_merchant_category_rules_keyword")),
    )
    op.create_index(
        op.f("ix_merchant_category_rules_category_id"),
        "merchant_category_rules",
        ["category_id"],
    )
    op.create_index(
        op.f("ix_merchant_category_rules_keyword"),
        "merchant_category_rules",
        ["keyword"],
    )

    with op.batch_alter_table("transactions") as batch_op:
        batch_op.add_column(sa.Column("receipt_fingerprint", sa.String(length=64), nullable=True))
        batch_op.create_index(
            op.f("ix_transactions_receipt_fingerprint"),
            ["receipt_fingerprint"],
        )


def downgrade() -> None:
    with op.batch_alter_table("transactions") as batch_op:
        batch_op.drop_index(op.f("ix_transactions_receipt_fingerprint"))
        batch_op.drop_column("receipt_fingerprint")

    op.drop_index(op.f("ix_merchant_category_rules_keyword"), table_name="merchant_category_rules")
    op.drop_index(
        op.f("ix_merchant_category_rules_category_id"), table_name="merchant_category_rules"
    )
    op.drop_table("merchant_category_rules")
