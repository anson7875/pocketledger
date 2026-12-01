"""Create settlement_records table.

Revision ID: 0005_create_settlement_records
Revises: 0004_create_split_groups_and_expenses
Create Date: 2026-12-01 16:05:00.000000

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0005_create_settlement_records"
down_revision: str | Sequence[str] | None = "0004_create_split_groups_and_expenses"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "settlement_records",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("group_id", sa.Integer(), nullable=False),
        sa.Column("from_member_id", sa.Integer(), nullable=False),
        sa.Column("to_member_id", sa.Integer(), nullable=False),
        sa.Column("amount", sa.String(length=32), nullable=False),
        sa.Column("currency", sa.String(length=3), nullable=False),
        sa.Column("settled_on", sa.Date(), nullable=False),
        sa.Column("note", sa.String(length=200), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["from_member_id"],
            ["group_members.id"],
            name=op.f("fk_settlement_records_from_member_id_group_members"),
            ondelete="RESTRICT",
        ),
        sa.ForeignKeyConstraint(
            ["group_id"],
            ["split_groups.id"],
            name=op.f("fk_settlement_records_group_id_split_groups"),
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["to_member_id"],
            ["group_members.id"],
            name=op.f("fk_settlement_records_to_member_id_group_members"),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_settlement_records")),
    )
    op.create_index(
        op.f("ix_settlement_records_from_member_id"),
        "settlement_records",
        ["from_member_id"],
    )
    op.create_index(
        op.f("ix_settlement_records_group_id"),
        "settlement_records",
        ["group_id"],
    )
    op.create_index(
        op.f("ix_settlement_records_settled_on"),
        "settlement_records",
        ["settled_on"],
    )
    op.create_index(
        op.f("ix_settlement_records_to_member_id"),
        "settlement_records",
        ["to_member_id"],
    )


def downgrade() -> None:
    op.drop_index(op.f("ix_settlement_records_to_member_id"), table_name="settlement_records")
    op.drop_index(op.f("ix_settlement_records_settled_on"), table_name="settlement_records")
    op.drop_index(op.f("ix_settlement_records_group_id"), table_name="settlement_records")
    op.drop_index(op.f("ix_settlement_records_from_member_id"), table_name="settlement_records")
    op.drop_table("settlement_records")
