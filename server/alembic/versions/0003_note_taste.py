"""Per-user note-taking taste (style guide for the AI).

Revision ID: 0003_note_taste
Revises: 0002_files
Create Date: 2026-12-06 02:00:00

"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0003_note_taste"
down_revision: Union[str, Sequence[str], None] = "0002_files"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column("users", sa.Column("note_taste", sa.Text(), nullable=False, server_default=""))
    op.add_column("users", sa.Column("note_taste_updated_at", sa.DateTime(timezone=True), nullable=True))


def downgrade() -> None:
    op.drop_column("users", "note_taste_updated_at")
    op.drop_column("users", "note_taste")
