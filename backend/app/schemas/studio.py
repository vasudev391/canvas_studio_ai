from typing import Any

from pydantic import BaseModel, Field, model_validator


class FileIn(BaseModel):
    name: str = Field(max_length=255)
    mime: str = Field(default="application/octet-stream", max_length=120)
    text: str | None = None
    data_url: str | None = None


class ChatIn(BaseModel):
    title: str = Field(default="Untitled", max_length=200)
    project_id: str | None = None
    style_id: str | None = None
    input: str = "prompt"


class ChatPatch(BaseModel):
    title: str | None = Field(default=None, max_length=200)
    archived: bool | None = None


class ReferenceIn(BaseModel):
    """What a chat's screens should look like: a project, a shared style, or neither."""

    project_id: str | None = None
    style_id: str | None = None

    @model_validator(mode="after")
    def _only_one(self):
        if self.project_id and self.style_id:
            raise ValueError("Choose a project or a style, not both.")
        return self


class GenerateIn(BaseModel):
    chat_id: str
    prompt: str = Field(max_length=20000)
    provider_id: str | None = None
    files: list[FileIn] = []
    # Approving a plan: build from it, with the answers to its questions.
    plan_message_id: str | None = None
    answers: list[str] = Field(default=[], max_length=20)


class Finding(BaseModel):
    """What the model found in one part of a file: a tab, some pages, a picture."""

    title: str = Field(max_length=300)
    text: str = Field(max_length=4000)


class PlanIn(BaseModel):
    chat_id: str
    prompt: str = Field(max_length=20000)
    provider_id: str | None = None
    files: list[FileIn] = []
    # Shown in the answer. The same text is already at the start of the file's text.
    findings: list[Finding] = Field(default=[], max_length=40)


class ReadPartIn(BaseModel):
    chat_id: str
    provider_id: str | None = None
    title: str = Field(max_length=300)
    text: str = Field(default="", max_length=60000)
    images: list[str] = Field(default=[], max_length=4)  # data URLs


class PdfIn(BaseModel):
    data_url: str


class AnalyzeIn(BaseModel):
    provider_id: str | None = None
    file: FileIn


class ProjectIn(BaseModel):
    name: str = Field(min_length=1, max_length=200)
    profile: dict[str, Any] | None = None
    state_management: str = ""
    files: list[FileIn] = []


class ProfileIn(BaseModel):
    profile: dict[str, Any]
    state_management: str = Field(default="", max_length=60)


class WidgetPatch(BaseModel):
    reuse: bool


class ProviderIn(BaseModel):
    name: str = Field(max_length=120)
    kind: str = "openAiCompatible"
    base_url: str = Field(max_length=500)
    model: str = Field(default="", max_length=200)
    api_key: str | None = None
    model_config = {"extra": "allow"}  # temperature, paths, headers… kept in settings_json


class IdIn(BaseModel):
    id: str


class StyleIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    description: str = Field(default="", max_length=2000)
    source_project_id: str | None = None
    profile: dict[str, Any] | None = None
    visibility: str = Field(default="private", pattern="^(private|everyone)$")


class StylePatch(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    description: str | None = Field(default=None, max_length=2000)
    profile: dict[str, Any] | None = None
    visibility: str | None = Field(default=None, pattern="^(private|everyone)$")


class CloneIn(BaseModel):
    url: str = Field(max_length=500)
    branch: str = Field(default="", max_length=200)
    token: str = Field(default="", max_length=500, repr=False)  # used once, never saved


class OfficialIn(BaseModel):
    official: bool


class ShareIn(BaseModel):
    email: str = Field(max_length=254)
    permission: str = Field(default="view", pattern="^(view|comment)$")


class ForkIn(BaseModel):
    revision: str | None = Field(default=None, max_length=4)


class CommentIn(BaseModel):
    body: str = Field(max_length=4000)
    revision: str | None = Field(default=None, max_length=4)
    parent_id: str | None = None
    x: float | None = Field(default=None, ge=0, le=1)
    y: float | None = Field(default=None, ge=0, le=1)
