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

final _start = 'start build proceed approve approved create generate begin'.split(' ').toSet();
final _yes = {..._start, ...'yes y yep yeah yup ya haan ha ok okay sure ready go'.split(' ')};
final _yesFillers = 'it now please i am im we are do the ui this ahead lets let us building creating designing with that thanks you can to screen screens design app for me a'.split(' ').toSet();

/// "yes", "ok go ahead", "I am ready, build it". Not "yes but make it blue":
/// any other word means there is something to read first.
bool isYes(String text) {
  final words = _wordsOf(text).toList();
  return words.any(_yes.contains) && words.every((w) => _yes.contains(w) || _yesFillers.contains(w));
}

/// After explaining a file, when the model asked nothing.
const nextScreen = 'Which screen should I plan first, or is there something you want to change or ask?';

/// Not just "yes", which may answer a question, but "start" or "build it".
bool isStart(String text) => isYes(text) && _wordsOf(text).any(_start.contains);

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
  return '$start ${waiting ? 'The plan above is ready. Say “start” to build it, or tell me what to change.' : _example}';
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
      // What I found in the files comes first, the question last.
      talk.add('You: ${m.text.length > 500 ? m.text.substring(m.text.length - 500) : m.text}');
    }
  }
  return (asked: asked, waiting: waiting, talk: talk);
}

/// The plan that [saying] would build: the last one, if it still waits and
/// nothing after it changes it. Questions I answered in between are fine; when I
/// asked one back, only a clear "start" counts, as "yes" may be the answer to it.
/// -1 when there is none.
int planToConfirm(List<ChatMessage> messages, {String saying = 'start'}) {
  final at = messages.lastIndexWhere((m) => m.plan != null || m.revision != null);
  if (at < 0 || !(messages[at].plan?.waiting ?? false)) return -1;
  final after = messages.skip(at + 1).toList();
  final asked = after.where((m) => m.sender == Sender.user && !m.text.startsWith(approvedText) && !(isSmallTalk(m.text) && m.attachments.isEmpty));
  if (asked.isEmpty) return at;
  // A change that failed, or new files, aren't in this plan.
  final failed = after.indexed.any((x) => x.$2.error && x.$1 > 0 && !after[x.$1 - 1].text.startsWith(approvedText));
  if (failed || asked.any((m) => m.attachments.isNotEmpty)) return -1;
  return isStart(saying) || !after.last.text.trimRight().endsWith('?') ? at : -1;
}

/// The last answer is an error, so my message before it can be sent again.
bool canRetry(List<ChatMessage> messages) => messages.length > 1 && messages.last.error && !messages.last.pending && messages[messages.length - 2].sender == Sender.user;

/// The answer says that I pressed Stop.
bool wasStopped(String answer) => answer.startsWith('You stopped this');

/// Where my last message is, when I can still change it. -1: there is none, or
/// it said yes to a plan.
int lastEditable(List<ChatMessage> messages) {
  final at = messages.lastIndexWhere((m) => m.sender == Sender.user);
  return at < 0 || messages[at].text.startsWith(approvedText) || messages.last.pending ? -1 : at;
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
