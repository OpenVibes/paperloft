"""Page cover (banner) image.

Revision ID: 0004_page_cover
Revises: 0003_note_taste
Create Date: 2026-12-12 03:00:00

"""
from __future__ import annotations

from typing import Sequence, Union

import sqlalchemy as sa
from alembic import op

revision: str = "0004_page_cover"
down_revision: Union[str, Sequence[str], None] = "0003_note_taste"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column("pages", sa.Column("cover", sa.Text(), nullable=True))
    op.add_column("page_revisions", sa.Column("cover", sa.Text(), nullable=True))


def downgrade() -> None:
    op.drop_column("page_revisions", "cover")
    op.drop_column("pages", "cover")
