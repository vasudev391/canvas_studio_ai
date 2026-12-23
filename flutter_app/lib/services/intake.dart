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

const notAScreen = 'Hi! That isn’t a screen I can design yet, so I haven’t built anything. Tell me what the screen is for and what should be on it, '
    'for example: “Login screen with mobile number and OTP”. You can also attach a screenshot or a requirements document.';
const unclearRequest = 'I’m not sure which screen you want, so I haven’t built anything. What is it for, who uses it, and what should be on it?';

/// Sent as my message when I approve a plan.
const approvedText = 'Approved the plan. Build it.';

/// My messages since the last screen was built, and the plan still waiting. A
/// reply to a plan or a question only makes sense together with these.
({List<ChatMessage> asked, DesignPlan? waiting}) openRequest(Iterable<ChatMessage> messages) {
  var asked = <ChatMessage>[];
  DesignPlan? waiting;
  for (final m in messages) {
    if (m.revision != null) {
      asked = [];
      waiting = null;
    } else if (m.sender == Sender.user) {
      if (!m.text.startsWith(approvedText) && (!isSmallTalk(m.text) || m.attachments.isNotEmpty)) asked.add(m);
    } else if (m.plan?.waiting ?? false) {
      waiting = m.plan;
    }
  }
  return (asked: asked, waiting: waiting);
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
