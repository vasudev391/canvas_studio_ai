"""revisions: HTML moves to guarded files (file_path, sha256, size_bytes)

Revision ID: b7c1e2d3a4f5
Revises: f80ad29cad34
Create Date: 2026-12-16 09:40:00.000000

Older rows keep their HTML in revisions.html and are still served from there.
"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = 'b7c1e2d3a4f5'
down_revision: Union[str, Sequence[str], None] = 'f80ad29cad34'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    with op.batch_alter_table('revisions', schema=None) as batch_op:
        batch_op.add_column(sa.Column('file_path', sa.String(length=500), nullable=False, server_default=''))
        batch_op.add_column(sa.Column('sha256', sa.String(length=64), nullable=False, server_default=''))
        batch_op.add_column(sa.Column('size_bytes', sa.Integer(), nullable=False, server_default='0'))


def downgrade() -> None:
    with op.batch_alter_table('revisions', schema=None) as batch_op:
        batch_op.drop_column('size_bytes')
        batch_op.drop_column('sha256')
        batch_op.drop_column('file_path')
