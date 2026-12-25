import '../data/models/models.dart';

/// Is this a request for a screen? What can be settled without the model is
/// settled here (mirrors backend/app/services/intake.py); the rest is the
/// model's call, the "kind" in [Prompts.planSystem].

final _words = RegExp(r'\p{L}[\p{L}\p{M}]*', unicode: true);

Iterable<String> _wordsOf(String text) => _words.allMatches(text.toLowerCase().replaceAll(RegExp('[’\']'), '')).map((m) => m[0]!);

final _smallTalk = 'hello hi hii hey hola namaste world there test testing tests tested check checking good morning afternoon evening night '
        'how are you r u thanks thank thx welcome bye lol hmm hmmm ping abc asdf asdfgh qwerty foo bar lorem ipsum'
    .split(' ')
    .toSet();

/// A greeting, a test word, or no words at all.
bool isSmallTalk(String text) => _wordsOf(text).every(_smallTalk.contains);

final _yes = 'yes y yep yeah yup ya haan ha ok okay sure ready proceed approve approved start build go'.split(' ').toSet();
final _yesFillers = 'it now please i am im we are do the ui this ahead lets let us building with that thanks'.split(' ').toSet();

/// "yes", "ok go ahead", "I am ready, build it". Not "yes but make it blue":
/// any other word means there is something to read first.
bool isYes(String text) {
  final words = _wordsOf(text).toList();
  return words.any(_yes.contains) && words.every((w) => _yes.contains(w) || _yesFillers.contains(w));
}

const _example = 'What screen would you like to design? For example: “Login screen with mobile number and OTP”. You can also attach a screenshot or a requirements document.';

/// Answers small talk like a person would, then steers back to the screen.
/// [waiting]: there is a plan they haven't said yes to.
String smallTalkReply(String text, {bool waiting = false}) {
  final words = _wordsOf(text).toSet();
  bool has(List<String> any) => any.any(words.contains);
  final start = has(['thanks', 'thank', 'thx'])
      ? 'You’re welcome!'
      : has(['bye', 'night'])
          ? 'Bye! Your chat is saved, so you can continue any time.'
          : has(['how'])
              ? 'I’m doing well, thank you!'
              : has(['hello', 'hi', 'hii', 'hey', 'hola', 'namaste', 'morning', 'afternoon', 'evening', 'welcome'])
                  ? 'Hello! I’m NJ Canvas AI, and I design app screens with you.'
                  : 'I’m here and ready to help.';
  return '$start ${waiting ? 'The plan above is ready. Say “yes” to build it, or tell me what to change.' : _example}';
}

const unclearRequest = 'I’m not sure which screen you want, so I haven’t built anything. What is it for, who uses it, and what should be on it?';

/// Sent as my message when I approve a plan.
const approvedText = 'Approved the plan. Build it.';

/// My messages since the last screen was built, the plan still waiting, and the
/// conversation of both sides. A reply to a plan or a question only makes sense
/// together with these.
({List<ChatMessage> asked, DesignPlan? waiting, List<String> talk}) openRequest(Iterable<ChatMessage> messages) {
  var asked = <ChatMessage>[];
  var talk = <String>[];
  var chatting = false;
  DesignPlan? waiting;
  for (final m in messages) {
    if (m.revision != null) {
      asked = [];
      talk = [];
      waiting = null;
    } else if (m.sender == Sender.user) {
      if (m.text.startsWith(approvedText)) continue;
      chatting = isSmallTalk(m.text) && m.attachments.isEmpty;
      if (chatting) continue;
      asked.add(m);
      talk.add('User: ${m.text}');
    } else if (m.plan != null) {
      if (m.plan!.waiting) waiting = m.plan;
    } else if (!chatting && !m.error && !m.pending) {
      talk.add('You: ${m.text}');
    }
  }
  return (asked: asked, waiting: waiting, talk: talk);
}

/// The plan a plain "yes" would build: the last one, if it is still waiting and
/// nothing but small talk, or a yes whose build failed, came after it. -1 when
/// there is none.
int planToConfirm(List<ChatMessage> messages) {
  final at = messages.lastIndexWhere((m) => m.plan != null || m.revision != null);
  if (at < 0 || !(messages[at].plan?.waiting ?? false)) return -1;
  final after = messages.skip(at + 1).where((m) => m.sender == Sender.user);
  return after.every((m) => m.text.startsWith(approvedText) || isSmallTalk(m.text) && m.attachments.isEmpty) ? at : -1;
}

/// What to say when an attachment gives the model nothing to work with.
String? cantRead(List<Attachment> files, {required bool vision, required String text}) {
  final images = files.where((a) => a.kind == AttachmentKind.image);
  final blank = files.where((a) => a.kind != AttachmentKind.image && (a.text ?? '').trim().isEmpty);
  if (blank.isNotEmpty) {
    return 'I couldn’t read any text in ${blank.map((a) => a.name).join(', ')}, so I haven’t built anything. It may be a scan or a protected file. '
        'Attach a version with selectable text, a screenshot of it, or describe the screen here.';
  }
  final described = text.trim().replaceFirst(RegExp(r'^recreate (this screen|the attached screenshot as a working screen)\.?', caseSensitive: false), '');
  if (images.isNotEmpty && !vision && images.length == files.length && isSmallTalk(described)) {
    return 'This AI model can’t look at images, so I can’t work from the screenshot. Describe the screen in words, or choose a model with “Reads images” turned on.';
  }
  return null;
}
