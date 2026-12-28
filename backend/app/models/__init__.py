"""Tables from spec §9. Importing this module registers them all on Base.metadata."""

from datetime import datetime

from sqlalchemy import JSON, Boolean, ForeignKey, Index, Integer, String, Text
from sqlalchemy.orm import Mapped, mapped_column

from app.db import Base, IdMixin, utcnow


class User(IdMixin, Base):
    __tablename__ = "users"
    email: Mapped[str] = mapped_column(String(254), unique=True, index=True)
    name: Mapped[str] = mapped_column(String(120))
    password_hash: Mapped[str] = mapped_column(String(255))
    role: Mapped[str] = mapped_column(String(20), default="user")  # user | admin | super_admin
    status: Mapped[str] = mapped_column(String(20), default="pending", index=True)  # pending | active | disabled | rejected
    department: Mapped[str] = mapped_column(String(120), default="")
    reason: Mapped[str] = mapped_column(Text, default="")
    must_change_password: Mapped[bool] = mapped_column(Boolean, default=False)
    failed_logins: Mapped[int] = mapped_column(Integer, default=0)
    locked_until: Mapped[datetime | None]
    approved_by: Mapped[str | None] = mapped_column(ForeignKey("users.id"))
    approved_at: Mapped[datetime | None]
    last_login_at: Mapped[datetime | None]
    last_active_at: Mapped[datetime | None]
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    deleted_at: Mapped[datetime | None]
    # The AI model this person picked; empty = the one the admin made active.
    llm_provider_id: Mapped[str | None] = mapped_column(String(36))


class RefreshToken(IdMixin, Base):
    __tablename__ = "refresh_tokens"
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    expires_at: Mapped[datetime]
    revoked_at: Mapped[datetime | None]
    user_agent: Mapped[str] = mapped_column(String(255), default="")
    ip: Mapped[str] = mapped_column(String(64), default="")
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class LoginEvent(IdMixin, Base):
    __tablename__ = "login_events"
    user_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), index=True)
    email_tried: Mapped[str] = mapped_column(String(254))
    success: Mapped[bool]
    reason: Mapped[str] = mapped_column(String(120), default="")
    ip: Mapped[str] = mapped_column(String(64), default="")
    user_agent: Mapped[str] = mapped_column(String(255), default="")
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class UsagePlan(IdMixin, Base):
    __tablename__ = "usage_plans"
    name: Mapped[str] = mapped_column(String(60))
    monthly_generations: Mapped[int]
    daily_generations: Mapped[int]
    max_upload_mb: Mapped[int]
    is_default: Mapped[bool] = mapped_column(Boolean, default=False)


class UserLimit(Base):
    __tablename__ = "user_limits"
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), primary_key=True)
    plan_id: Mapped[str | None] = mapped_column(ForeignKey("usage_plans.id"))
    monthly_override: Mapped[int | None]
    daily_override: Mapped[int | None]
    allowed_provider_ids: Mapped[list | None] = mapped_column(JSON)
    updated_by: Mapped[str | None] = mapped_column(ForeignKey("users.id"))
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)
    # Set by "reset today": usage before this moment does not count toward today's cap.
    day_reset_at: Mapped[datetime | None]


class UsageTopup(IdMixin, Base):
    __tablename__ = "usage_topups"
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    month: Mapped[str] = mapped_column(String(7))  # YYYY-MM (IST)
    extra_generations: Mapped[int]
    reason: Mapped[str] = mapped_column(String(255), default="")
    granted_by: Mapped[str | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class UsageEvent(IdMixin, Base):
    __tablename__ = "usage_events"
    __table_args__ = (Index("ix_usage_user_time", "user_id", "created_at"),)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    chat_id: Mapped[str | None] = mapped_column(String(36))
    provider_id: Mapped[str | None] = mapped_column(String(36))
    model: Mapped[str] = mapped_column(String(120), default="")
    kind: Mapped[str] = mapped_column(String(20))  # generate | srs | test
    success: Mapped[bool]
    error: Mapped[str] = mapped_column(Text, default="")
    prompt_tokens: Mapped[int] = mapped_column(Integer, default=0)
    completion_tokens: Mapped[int] = mapped_column(Integer, default=0)
    seconds: Mapped[float] = mapped_column(default=0.0)
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class Project(IdMixin, Base):
    __tablename__ = "projects"
    owner_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    name: Mapped[str] = mapped_column(String(200))
    state_management: Mapped[str] = mapped_column(String(60), default="")
    widget_count: Mapped[int] = mapped_column(Integer, default=0)
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    deleted_at: Mapped[datetime | None]


class DesignProfileRow(Base):
    __tablename__ = "design_profiles"
    project_id: Mapped[str] = mapped_column(ForeignKey("projects.id"), primary_key=True)
    profile_json: Mapped[dict] = mapped_column(JSON, default=dict)
    scanned_files: Mapped[int] = mapped_column(Integer, default=0)
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)


class Chat(IdMixin, Base):
    __tablename__ = "chats"
    __table_args__ = (Index("ix_chats_user_updated", "user_id", "updated_at"),)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    project_id: Mapped[str | None] = mapped_column(ForeignKey("projects.id"))
    style_id: Mapped[str | None] = mapped_column(ForeignKey("styles.id"), index=True)
    title: Mapped[str] = mapped_column(String(200))
    input_kind: Mapped[str] = mapped_column(String(20), default="text")
    archived: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(default=utcnow)
    deleted_at: Mapped[datetime | None]


class Message(IdMixin, Base):
    __tablename__ = "messages"
    __table_args__ = (Index("ix_messages_chat_time", "chat_id", "created_at"),)
    chat_id: Mapped[str] = mapped_column(ForeignKey("chats.id"))
    sender: Mapped[str] = mapped_column(String(10))  # user | ai
    text: Mapped[str] = mapped_column(Text, default="")
    revision_id: Mapped[str | None] = mapped_column(String(36))
    error: Mapped[str] = mapped_column(Text, default="")
    # A design plan waiting for approval: summary, questions, status, answers.
    plan_json: Mapped[dict | None] = mapped_column(JSON)
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class AttachmentRow(IdMixin, Base):
    __tablename__ = "attachments"
    message_id: Mapped[str | None] = mapped_column(ForeignKey("messages.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    file_name: Mapped[str] = mapped_column(String(255))
    mime: Mapped[str] = mapped_column(String(120), default="application/octet-stream")
    size_bytes: Mapped[int] = mapped_column(Integer, default=0)
    storage_path: Mapped[str] = mapped_column(String(500), default="")
    text_excerpt: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class Revision(IdMixin, Base):
    __tablename__ = "revisions"
    chat_id: Mapped[str] = mapped_column(ForeignKey("chats.id"), index=True)
    label: Mapped[str] = mapped_column(String(4))
    note: Mapped[str] = mapped_column(String(255), default="")
    html: Mapped[str] = mapped_column(Text)
    model: Mapped[str] = mapped_column(String(120), default="")
    seconds: Mapped[float] = mapped_column(default=0.0)
    is_alternative: Mapped[bool] = mapped_column(Boolean, default=False)
    created_by: Mapped[str] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class LlmProviderRow(IdMixin, Base):
    __tablename__ = "llm_providers"
    name: Mapped[str] = mapped_column(String(120))
    kind: Mapped[str] = mapped_column(String(40))
    base_url: Mapped[str] = mapped_column(String(500))
    model: Mapped[str] = mapped_column(String(200))
    api_key_encrypted: Mapped[str] = mapped_column(Text, default="")
    settings_json: Mapped[dict] = mapped_column(JSON, default=dict)
    is_active: Mapped[bool] = mapped_column(Boolean, default=False)
    # Set = added by that person, and only they can see and use it. Empty = shared.
    owner_id: Mapped[str | None] = mapped_column(String(36), index=True)
    created_by: Mapped[str | None] = mapped_column(ForeignKey("users.id"))
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)


class AuditLog(IdMixin, Base):
    __tablename__ = "audit_logs"
    actor_id: Mapped[str | None] = mapped_column(ForeignKey("users.id"), index=True)
    action: Mapped[str] = mapped_column(String(60), index=True)
    target_type: Mapped[str] = mapped_column(String(40), default="")
    target_id: Mapped[str] = mapped_column(String(36), default="")
    before_json: Mapped[dict | None] = mapped_column(JSON)
    after_json: Mapped[dict | None] = mapped_column(JSON)
    ip: Mapped[str] = mapped_column(String(64), default="")
    created_at: Mapped[datetime] = mapped_column(default=utcnow, index=True)


class AppSetting(Base):
    __tablename__ = "app_settings"
    key: Mapped[str] = mapped_column(String(60), primary_key=True)
    value_json: Mapped[dict | list | str | int | bool | None] = mapped_column(JSON)
    updated_by: Mapped[str | None] = mapped_column(ForeignKey("users.id"))
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)


class EmailOutbox(IdMixin, Base):
    __tablename__ = "email_outbox"
    to_email: Mapped[str] = mapped_column(String(254))
    template: Mapped[str] = mapped_column(String(60))
    payload_json: Mapped[dict] = mapped_column(JSON, default=dict)
    status: Mapped[str] = mapped_column(String(20), default="queued")  # queued | sent | failed
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    sent_at: Mapped[datetime | None]
    created_at: Mapped[datetime] = mapped_column(default=utcnow)


class PasswordReset(IdMixin, Base):
    __tablename__ = "password_resets"
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    token_hash: Mapped[str] = mapped_column(String(64))
    expires_at: Mapped[datetime]
    used_at: Mapped[datetime | None]


class Style(IdMixin, Base):
    """A published design look (from a reference project) others can build with."""

    __tablename__ = "styles"
    owner_id: Mapped[str] = mapped_column(ForeignKey("users.id"), index=True)
    name: Mapped[str] = mapped_column(String(120))
    description: Mapped[str] = mapped_column(Text, default="")
    source_project_id: Mapped[str | None] = mapped_column(ForeignKey("projects.id"))
    profile_json: Mapped[dict] = mapped_column(JSON, default=dict)
    version: Mapped[int] = mapped_column(Integer, default=1)
    visibility: Mapped[str] = mapped_column(String(20), default="private")  # private | everyone
    is_official: Mapped[bool] = mapped_column(Boolean, default=False)
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    updated_at: Mapped[datetime] = mapped_column(default=utcnow, onupdate=utcnow)
    deleted_at: Mapped[datetime | None]


class ChatShare(IdMixin, Base):
    """A chat shared with one colleague, to view or to comment."""

    __tablename__ = "chat_shares"
    __table_args__ = (Index("ix_chat_shares_user", "user_id", "revoked_at"),)
    chat_id: Mapped[str] = mapped_column(ForeignKey("chats.id"), index=True)
    user_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    permission: Mapped[str] = mapped_column(String(20), default="view")  # view | comment
    created_by: Mapped[str] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    revoked_at: Mapped[datetime | None]


class Comment(IdMixin, Base):
    """Feedback on a chat, pinned to a revision and optionally a spot on the preview."""

    __tablename__ = "comments"
    __table_args__ = (Index("ix_comments_chat_time", "chat_id", "created_at"),)
    chat_id: Mapped[str] = mapped_column(ForeignKey("chats.id"))
    revision: Mapped[str | None] = mapped_column(String(4))
    parent_id: Mapped[str | None] = mapped_column(ForeignKey("comments.id"))
    author_id: Mapped[str] = mapped_column(ForeignKey("users.id"))
    body: Mapped[str] = mapped_column(Text)
    x: Mapped[float | None]
    y: Mapped[float | None]
    resolved_at: Mapped[datetime | None]
    resolved_by: Mapped[str | None] = mapped_column(ForeignKey("users.id"))
    created_at: Mapped[datetime] = mapped_column(default=utcnow)
    deleted_at: Mapped[datetime | None]


class ErrorGroup(IdMixin, Base):
    """One bug, however often it happens: same place and same message count up here."""

    __tablename__ = "error_groups"
    fingerprint: Mapped[str] = mapped_column(String(64), unique=True)
    source: Mapped[str] = mapped_column(String(10), index=True)  # app | server | model
    kind: Mapped[str] = mapped_column(String(120), default="")  # exception type
    message: Mapped[str] = mapped_column(Text, default="")
    stack: Mapped[str] = mapped_column(Text, default="")
    place: Mapped[str] = mapped_column(String(200), default="")  # screen or API route
    client: Mapped[str] = mapped_column(String(255), default="")  # browser of the latest report
    count: Mapped[int] = mapped_column(Integer, default=0)
    user_ids: Mapped[list] = mapped_column(JSON, default=list)  # who was hit, at most errors.MAX_USERS
    status: Mapped[str] = mapped_column(String(10), default="open", index=True)  # open | fixed
    came_back: Mapped[bool] = mapped_column(Boolean, default=False)  # seen again after being marked fixed
    first_seen: Mapped[datetime] = mapped_column(default=utcnow)
    last_seen: Mapped[datetime] = mapped_column(default=utcnow, index=True)
