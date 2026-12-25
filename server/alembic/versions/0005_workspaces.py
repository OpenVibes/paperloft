"""Workspaces table and workspace_id column on pages.

Revision ID: 0005_workspaces
Revises: 0004_page_cover
Create Date: 2026-12-26 02:20:00

"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision: str = "0005_workspaces"
down_revision: Union[str, Sequence[str], None] = "0004_page_cover"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.create_table(
        "workspaces",
        sa.Column("id", postgresql.UUID(as_uuid=True), primary_key=True, nullable=False),
        sa.Column(
            "user_id",
            postgresql.UUID(as_uuid=True),
            sa.ForeignKey("users.id", ondelete="CASCADE"),
            nullable=False,
        ),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("icon", sa.Text(), nullable=True),
        sa.Column("sort_order", sa.Double(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("purged", sa.Boolean(), nullable=False, server_default=sa.text("false")),
        sa.Column("rev", sa.Integer(), nullable=False),
        sa.Column("seq", sa.BigInteger(), nullable=False),
    )
    op.create_index("ix_workspaces_user_seq", "workspaces", ["user_id", "seq"])

    op.add_column("pages", sa.Column("workspace_id", postgresql.UUID(as_uuid=True), nullable=True))
    op.create_index("ix_pages_user_workspace", "pages", ["user_id", "workspace_id"])
    op.add_column(
        "page_revisions", sa.Column("workspace_id", postgresql.UUID(as_uuid=True), nullable=True)
    )


def downgrade() -> None:
    op.drop_column("page_revisions", "workspace_id")
    op.drop_index("ix_pages_user_workspace", table_name="pages")
    op.drop_column("pages", "workspace_id")
    op.drop_index("ix_workspaces_user_seq", table_name="workspaces")
    op.drop_table("workspaces")
