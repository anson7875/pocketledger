"""Create split_groups, group_members, group_expenses, and expense_splits tables.

Revision ID: 0004_create_split_groups_and_expenses
Revises: 0003_create_transactions
Create Date: 2026-12-01 13:12:00.000000

"""

from collections.abc import Sequence

import sqlalchemy as sa
from alembic import op

revision: str = "0004_create_split_groups_and_expenses"
down_revision: str | Sequence[str] | None = "0003_create_transactions"
branch_labels: str | Sequence[str] | None = None
depends_on: str | Sequence[str] | None = None


def upgrade() -> None:
    op.create_table(
        "split_groups",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("name", sa.String(length=80), nullable=False),
        sa.Column("currency", sa.String(length=3), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_split_groups")),
    )
    op.create_table(
        "group_members",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("group_id", sa.Integer(), nullable=False),
        sa.Column("name", sa.String(length=60), nullable=False),
        sa.Column("is_self", sa.Boolean(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["group_id"],
            ["split_groups.id"],
            name=op.f("fk_group_members_group_id_split_groups"),
            ondelete="CASCADE",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_group_members")),
        sa.UniqueConstraint("group_id", "name", name="uq_group_members_group_name"),
    )
    op.create_index(op.f("ix_group_members_group_id"), "group_members", ["group_id"])

    op.create_table(
        "group_expenses",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("group_id", sa.Integer(), nullable=False),
        sa.Column("payer_member_id", sa.Integer(), nullable=False),
        sa.Column("description", sa.String(length=200), nullable=False),
        sa.Column("total_amount", sa.String(length=32), nullable=False),
        sa.Column("currency", sa.String(length=3), nullable=False),
        sa.Column("split_mode", sa.String(length=20), nullable=False),
        sa.Column("rounding_mode", sa.String(length=20), nullable=False),
        sa.Column("occurred_on", sa.Date(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.ForeignKeyConstraint(
            ["group_id"],
            ["split_groups.id"],
            name=op.f("fk_group_expenses_group_id_split_groups"),
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["payer_member_id"],
            ["group_members.id"],
            name=op.f("fk_group_expenses_payer_member_id_group_members"),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_group_expenses")),
    )
    op.create_index(op.f("ix_group_expenses_group_id"), "group_expenses", ["group_id"])
    op.create_index(op.f("ix_group_expenses_occurred_on"), "group_expenses", ["occurred_on"])
    op.create_index(
        op.f("ix_group_expenses_payer_member_id"), "group_expenses", ["payer_member_id"]
    )

    op.create_table(
        "expense_splits",
        sa.Column("id", sa.Integer(), autoincrement=True, nullable=False),
        sa.Column("group_expense_id", sa.Integer(), nullable=False),
        sa.Column("member_id", sa.Integer(), nullable=False),
        sa.Column("share_amount", sa.String(length=32), nullable=False),
        sa.Column("share_weight", sa.String(length=32), nullable=True),
        sa.ForeignKeyConstraint(
            ["group_expense_id"],
            ["group_expenses.id"],
            name=op.f("fk_expense_splits_group_expense_id_group_expenses"),
            ondelete="CASCADE",
        ),
        sa.ForeignKeyConstraint(
            ["member_id"],
            ["group_members.id"],
            name=op.f("fk_expense_splits_member_id_group_members"),
            ondelete="RESTRICT",
        ),
        sa.PrimaryKeyConstraint("id", name=op.f("pk_expense_splits")),
        sa.UniqueConstraint(
            "group_expense_id", "member_id", name="uq_expense_splits_expense_member"
        ),
    )
    op.create_index(
        op.f("ix_expense_splits_group_expense_id"), "expense_splits", ["group_expense_id"]
    )
    op.create_index(op.f("ix_expense_splits_member_id"), "expense_splits", ["member_id"])


def downgrade() -> None:
    op.drop_index(op.f("ix_expense_splits_member_id"), table_name="expense_splits")
    op.drop_index(op.f("ix_expense_splits_group_expense_id"), table_name="expense_splits")
    op.drop_table("expense_splits")

    op.drop_index(op.f("ix_group_expenses_payer_member_id"), table_name="group_expenses")
    op.drop_index(op.f("ix_group_expenses_occurred_on"), table_name="group_expenses")
    op.drop_index(op.f("ix_group_expenses_group_id"), table_name="group_expenses")
    op.drop_table("group_expenses")

    op.drop_index(op.f("ix_group_members_group_id"), table_name="group_members")
    op.drop_table("group_members")

    op.drop_table("split_groups")
