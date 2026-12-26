"""Collections: workspaces an app writes into, keys that know their app, and who wrote a revision.

Only adds nullable or defaulted columns. No page, revision or workspace row is touched, so `rev` and
`seq` stay as they are and no client has to pull anything again.

Revision ID: 0007_collections
Revises: 0006_accounts
Create Date: 2026-12-26 21:00:00

"""
from __future__ import annotations

import sqlalchemy as sa
from alembic import op
from sqlalchemy.dialects import postgresql

revision = "0007_collections"
down_revision = "0006_accounts"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.add_column("workspaces", sa.Column("kind", sa.Text(), nullable=False, server_default="own"))
    op.add_column("workspaces", sa.Column("app_name", sa.Text(), nullable=True))
    op.add_column("workspaces", sa.Column("color", sa.Text(), nullable=True))
    op.add_column("workspaces", sa.Column("cover", sa.Text(), nullable=True))
    op.create_check_constraint(
        "ck_workspaces_kind",
        "workspaces",
        "(kind = 'own' AND app_name IS NULL) OR (kind = 'app' AND app_name IS NOT NULL)",
    )
    # One live collection per app and person.
    op.create_index(
        "uq_workspaces_user_app",
        "workspaces",
        ["user_id", sa.text("lower(btrim(app_name))")],
        unique=True,
        postgresql_where=sa.text("kind = 'app' AND purged IS FALSE"),
    )

    op.add_column("api_tokens", sa.Column("app_name", sa.Text(), nullable=True))

    # No foreign key: the history keeps saying which key wrote a page after the key is revoked.
    op.add_column(
        "page_revisions", sa.Column("token_id", postgresql.UUID(as_uuid=True), nullable=True)
    )
    op.add_column("page_revisions", sa.Column("app_name", sa.Text(), nullable=True))


def downgrade() -> None:
    op.drop_column("page_revisions", "app_name")
    op.drop_column("page_revisions", "token_id")
    op.drop_column("api_tokens", "app_name")
    op.drop_index("uq_workspaces_user_app", table_name="workspaces")
    op.drop_constraint("ck_workspaces_kind", "workspaces", type_="check")
    op.drop_column("workspaces", "cover")
    op.drop_column("workspaces", "color")
    op.drop_column("workspaces", "app_name")
    op.drop_column("workspaces", "kind")
