"""Is this a request for a screen? What can be settled without the model is
settled here; the rest is the model's call (PLAN_SYSTEM's "kind")."""

import re

from app.schemas.studio import FileIn

# Mirrors flutter_app/lib/services/intake.dart.
_SMALL_TALK = set(
    "hello hi hii hey hola namaste world there test testing tests tested check checking good morning afternoon evening night "
    "how are you r u thanks thank thx welcome bye lol hmm hmmm ping abc asdf asdfgh qwerty foo bar lorem ipsum".split()
)
EXAMPLE = 'What screen would you like to design? For example: "Login screen with mobile number and OTP". You can also attach a screenshot or a requirements document.'
# After explaining a file, when the model asked nothing.
NEXT_SCREEN = "Which screen should I plan first, or is there something you want to change or ask?"

UNCLEAR = "I'm not sure which screen you want, so I haven't built anything. What is it for, who uses it, and what should be on it?"


def small_talk(text: str) -> bool:
    """A greeting, a test word, or no words at all. Anything else gets a proper look."""
    words = re.findall(r"[^\W\d_]+", text.lower())
    return not words or all(w in _SMALL_TALK for w in words)


def small_talk_reply(text: str, waiting: bool = False) -> str:
    """Answers small talk like a person would, then steers back to the screen.
    [waiting]: there is a plan they haven't said yes to."""
    words = set(re.findall(r"[^\W\d_]+", text.lower()))
    if words & {"thanks", "thank", "thx"}:
        start = "You're welcome!"
    elif words & {"bye", "night"}:
        start = "Bye! Your chat is saved, so you can continue any time."
    elif "how" in words:
        start = "I'm doing well, thank you!"
    elif words & {"hello", "hi", "hii", "hey", "hola", "namaste", "morning", "afternoon", "evening", "welcome"}:
        start = "Hello! I'm NJ Canvas AI, and I design app screens with you."
    else:
        start = "I'm here and ready to help."
    return f"{start} " + ('The plan above is ready. Say "yes" to build it, or tell me what to change.' if waiting else EXAMPLE)


def cant_read(files: list[FileIn], vision: bool, text: str) -> str | None:
    """What to say when an attachment gives the model nothing to work with."""
    blank = [f.name for f in files if not (f.text or "").strip() and not f.data_url]
    if blank:
        return (
            f"I couldn't read any text in {', '.join(blank)}, so I haven't built anything. It may be a scan or a protected file. "
            "Attach a version with selectable text, a screenshot of it, or describe the screen here."
        )
    images = [f for f in files if f.data_url]
    described = re.sub(r"^recreate (this screen|the attached screenshot as a working screen)\.?", "", text.strip(), flags=re.I)
    if images and not vision and not any(f.text for f in files) and small_talk(described):
        return (
            "This AI model can't look at images, so I can't work from the screenshot. Describe the screen in words, "
            'or ask an admin to choose a model with "Reads images" turned on.'
        )
    return None
