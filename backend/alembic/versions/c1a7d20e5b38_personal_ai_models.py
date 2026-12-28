"""personal AI models: llm_providers.owner_id, users.llm_provider_id

Revision ID: c1a7d20e5b38
Revises: 22689a02e79e
Create Date: 2026-12-27 12:00:00

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = 'c1a7d20e5b38'
down_revision: Union[str, Sequence[str], None] = '22689a02e79e'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    with op.batch_alter_table('llm_providers', schema=None) as batch_op:
        batch_op.add_column(sa.Column('owner_id', sa.String(length=36), nullable=True))
        batch_op.create_index(batch_op.f('ix_llm_providers_owner_id'), ['owner_id'], unique=False)
    with op.batch_alter_table('users', schema=None) as batch_op:
        batch_op.add_column(sa.Column('llm_provider_id', sa.String(length=36), nullable=True))


def downgrade() -> None:
    with op.batch_alter_table('users', schema=None) as batch_op:
        batch_op.drop_column('llm_provider_id')
    # Without owner_id a personal model would become everyone's.
    op.execute("DELETE FROM llm_providers WHERE owner_id IS NOT NULL")
    with op.batch_alter_table('llm_providers', schema=None) as batch_op:
        batch_op.drop_index(batch_op.f('ix_llm_providers_owner_id'))
        batch_op.drop_column('owner_id')
