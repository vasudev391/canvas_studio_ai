import 'package:flutter/painting.dart';

import '../models/models.dart';

/// Starting data for [MockStudioDataSource]. Project names, colours and
/// widgets are placeholders: replace them with NJ's real ones.
class MockSeed {
  static const user = UserProfile(
    name: 'Vasudev Vyas',
    email: 'vasudev.vyas@njgroup.example',
    department: 'Mobile Engineering',
    role: 'Developer · Team lead',
  );

  static List<ReferenceProject> projects() => const [
        ReferenceProject(id: 'p1', name: 'partner_desk_mobile', path: r'D:\work\flutter\partner_desk_mobile', flutterVersion: '3.38', stateManagement: 'Riverpod', widgetCount: 47, chatCount: 9),
        ReferenceProject(id: 'p2', name: 'investor_app_v3', path: r'D:\work\flutter\investor_app_v3', flutterVersion: '3.32', stateManagement: 'Bloc', widgetCount: 63, chatCount: 4),
        ReferenceProject(id: 'p3', name: 'nj_common_widgets', path: r'D:\work\flutter\nj_common_widgets', flutterVersion: '3.35', stateManagement: 'package', widgetCount: 31, chatCount: 2, status: AnalysisStatus.stale),
      ];

  static const profile = DesignProfile(
    colors: [
      ColorToken('primary', 0x1F4FB8),
      ColorToken('primaryDark', 0x12306B),
      ColorToken('secondary', 0x3FA7A0),
      ColorToken('background', 0xF4F6FA),
      ColorToken('textPrimary', 0x172033),
      ColorToken('textSecondary', 0x5B6478),
      ColorToken('success', 0x1E8A4C),
      ColorToken('error', 0xC23B32),
      ColorToken('warning', 0xE0A030),
    ],
    type: [
      TypeToken('h1', 'Portfolio value', 24, 32, 600),
      TypeToken('title', 'Investment distribution', 16, 24, 600),
      TypeToken('body', 'Bluechip Equity Fund · Direct Growth', 14, 20, 400),
      TypeToken('caption', 'NAV as of 10 Dec', 11, 16, 400),
    ],
    spacing: [4, 8, 12, 16, 24, 32],
    radii: [8, 12],
    fontFamily: 'Poppins · AppTextStyles',
    folders: 'lib/\n├─ core/  utils, extensions\n├─ theme/ app_colors, app_theme\n├─ widgets/  ◆ shared\n├─ features/\n│  └─ portfolio/\n│     ├─ screens/\n│     └─ providers/\n└─ routes/ app_router.dart',
    conventions: {
      'State': 'Riverpod · providers per feature',
      'Routing': 'go_router · named routes',
      'Naming': 'snake_case_screen.dart',
      'Helpers': 'AppSpacing, CurrencyFormat, context.textTheme',
    },
    hardCodedColours: 3,
    scannedFiles: 412,
    widgets: [
      CommonWidget('PrimaryButton', 'Button', 118),
      CommonWidget('SecondaryButton', 'Button', 64),
      CommonWidget('NJTextField', 'Input', 92),
      CommonWidget('NJDropdown', 'Input', 31),
      CommonWidget('NJCard', 'Card', 57),
      CommonWidget('AppScaffold', 'App bar', 80),
      CommonWidget('NJBottomSheet', 'Sheet', 22),
      CommonWidget('FundListTile', 'List item', 19),
      CommonWidget('NJTabBar', 'Tabs', 14),
      CommonWidget('NJCheckbox', 'Checkbox', 26),
      CommonWidget('OldLoader', 'Loading', 3, reuse: false),
    ],
  );

  static List<Chat> chats() {
    final now = DateTime.now();
    DateTime ago(Duration d) => now.subtract(d);
    return [
      Chat(
        id: 'c1',
        title: 'Portfolio summary',
        projectId: 'p1',
        input: InputKind.prompt,
        updated: ago(const Duration(minutes: 3)),
        revisions: [
          Revision(id: 'A', note: 'First generation from prompt', time: ago(const Duration(minutes: 9)), layout: SummaryLayout.rows, diff: '2 files · 1 new widget'),
          Revision(id: 'A1', note: 'Alternative — split layout', time: ago(const Duration(minutes: 9)), layout: SummaryLayout.splitCard, diff: 'not used', alternative: true),
          Revision(id: 'B', note: 'Summary as card, gradient from theme', time: ago(const Duration(minutes: 3)), layout: SummaryLayout.gradientCard, diff: '+18 −9 · 1 file'),
        ],
        messages: const [
          ChatMessage(sender: Sender.user, text: 'Create a portfolio summary screen with total investment, current value, profit/loss and investment distribution.'),
          ChatMessage(
            sender: Sender.ai,
            revision: 'A',
            text: 'Done. I used your existing widgets and AppColors — no new colours or text styles.',
            reused: ['AppScaffold', 'NJCard', 'AmountText', 'DonutChart', 'FundListTile', 'PrimaryButton'],
            created: ['AllocationLegend'],
          ),
          ChatMessage(sender: Sender.user, text: 'Change the investment summary section to a card layout and add a gradient background.'),
          ChatMessage(
            sender: Sender.ai,
            revision: 'B',
            text: 'Updated. The gradient runs from AppColors.primary to primaryDark, so it stays inside your theme.',
            steps: [
              GenStep('Read theme & widget profile', done: true),
              GenStep('Mapped layout to NJCard', done: true),
              GenStep('Wrote portfolio_summary_screen.dart', done: true),
            ],
          ),
        ],
      ),
      Chat(
        id: 'c2',
        title: 'Competitor fund list',
        projectId: 'p1',
        input: InputKind.screenshot,
        updated: ago(const Duration(hours: 2)),
        revisions: [Revision(id: 'A', note: 'Recreated from screenshot', time: ago(const Duration(hours: 2)), layout: SummaryLayout.rows)],
        messages: const [ChatMessage(sender: Sender.ai, text: 'Recreated with 4 existing widgets and 1 new FilterChipRow.', revision: 'A')],
      ),
      Chat(
        id: 'c3',
        title: 'SIP calculator flow',
        projectId: 'p1',
        input: InputKind.prompt,
        updated: ago(const Duration(days: 2)),
        revisions: [Revision(id: 'D', note: 'Slider from goal planner', time: ago(const Duration(days: 2)), layout: SummaryLayout.gradientCard)],
        messages: const [ChatMessage(sender: Sender.user, text: 'Use the slider from the goal planner for the monthly amount.')],
      ),
      Chat(
        id: 'c4',
        title: 'Fund details — from SRS',
        projectId: 'p2',
        input: InputKind.srs,
        updated: ago(const Duration(days: 3)),
        revisions: [Revision(id: 'A', note: 'S1–S3 generated', time: ago(const Duration(days: 3)), layout: SummaryLayout.rows)],
        messages: const [ChatMessage(sender: Sender.ai, text: 'Generated S1–S3. S4 Confirmation is waiting.', revision: 'A')],
      ),
      Chat(
        id: 'c5',
        title: 'KYC document upload',
        projectId: 'p1',
        input: InputKind.prompt,
        updated: ago(const Duration(days: 4)),
        revisions: [Revision(id: 'C', note: 'Blurry image retry state', time: ago(const Duration(days: 4)), layout: SummaryLayout.rows)],
        messages: const [ChatMessage(sender: Sender.user, text: 'Add a retry state when the PAN image is blurry.')],
      ),
    ];
  }

  static List<Prototype> prototypes() {
    final now = DateTime.now();
    return [
      Prototype(id: 'pr1', name: 'Portfolio flow', projectId: 'p1', screens: 4, revision: 'B', access: Access.organisation, updated: now.subtract(const Duration(minutes: 3)), link: 'studio.njgroup/p/7f3k-portfolio'),
      Prototype(id: 'pr2', name: 'SIP calculator', projectId: 'p1', screens: 2, revision: 'D', access: Access.private, updated: now.subtract(const Duration(days: 2)), link: 'studio.njgroup/p/2ac9-sip'),
      Prototype(id: 'pr3', name: 'Fund details (SRS)', projectId: 'p2', screens: 3, revision: 'A', access: Access.people, updated: now.subtract(const Duration(days: 3)), people: const ['vrushti.bhatt', 'abhishek.choksi'], link: 'studio.njgroup/p/9d1e-fund'),
      Prototype(id: 'pr4', name: 'KYC upload', projectId: 'p1', screens: 3, revision: 'C', access: Access.private, updated: now.subtract(const Duration(days: 8)), link: 'studio.njgroup/p/k3y0-kyc'),
    ];
  }

  static const srs = SrsAnalysis(
    fileName: 'Fund_Details_SRS_v2.pdf',
    pages: 14,
    paragraphs: [
      SrsParagraph('S2', 'FR-4.1 The Fund Details screen shall show fund name, category, risk level, NAV with date, invested amount, current value and returns.'),
      SrsParagraph(null, 'FR-4.2 The user shall switch returns between 1Y, 3Y and 5Y.'),
      SrsParagraph(null, 'FR-4.3 Data refreshes when the screen opens. If NAV is older than one day, a notice is shown.'),
      SrsParagraph('S3', 'FR-4.4 Tapping Invest opens the Invest Amount screen. Amount must be ≥ ₹500 and in multiples of ₹100.'),
      SrsParagraph('S4', 'FR-4.5 After payment, a confirmation screen shows the order ID and expected allotment date.'),
    ],
    screens: [
      SrsScreen('S1', 'Fund list', 'search · category filter · → S2', 'FR-3.x'),
      SrsScreen('S2', 'Fund details', '7 fields · 1Y/3Y/5Y tabs · stale-NAV notice · Invest → S3', 'FR-4.1–4.3'),
      SrsScreen('S3', 'Invest amount', 'amount field · min ₹500 · step ₹100 · → S4', 'FR-4.4'),
      SrsScreen('S4', 'Order confirmation', 'order ID · allotment date', 'FR-4.5', selected: false),
    ],
    question: 'FR-4.3 doesn’t say what the stale-NAV notice says. I’ll use an NJBanner with “NAV last updated [date]” unless you tell me otherwise.',
  );

  /// Fill in the real server address and model name (from seniors).
  static List<LlmProvider> llmProviders() => const [
        LlmProvider(id: 'm1', name: 'Qwen 3.8 · NJ server', kind: LlmKind.vllm, baseUrl: 'http://[server-ip]:8000/v1', model: '', maxParallel: 3, contextWindow: 131072),
        LlmProvider(id: 'm2', name: 'Ollama on this PC', kind: LlmKind.ollama, baseUrl: 'http://localhost:11434/v1', model: 'qwen3:8b', reasoning: ReasoningEffort.off, maxParallel: 1),
      ];

  static const screenshot = ScreenshotAnalysis(
    fileName: 'competitor_fund_list.png · 1080×2340',
    parts: [
      DetectedPart('App bar', 'NJAppBar', 94, Rect.fromLTWH(0.02, 0.015, 0.96, 0.07)),
      DetectedPart('Search field', 'NJTextField.search', 91, Rect.fromLTWH(0.02, 0.115, 0.96, 0.06)),
      DetectedPart('Filter chips', null, 0, Rect.fromLTWH(0.02, 0.21, 0.96, 0.05)),
      DetectedPart('Fund list ×5', 'FundListTile', 88, Rect.fromLTWH(0.02, 0.29, 0.96, 0.44)),
      DetectedPart('Bottom nav', 'NJBottomNav', 97, Rect.fromLTWH(0.02, 0.89, 0.96, 0.085)),
    ],
    colours: [
      ColourMatch(0x2459C8, 0x1F4FB8, 'primary'),
      ColourMatch(0xF7F8FB, 0xF4F6FA, 'background'),
      ColourMatch(0x22A060, 0x1E8A4C, 'success'),
    ],
    spacingNote: 'Spacing read as 16 / 12 / 8 — matches AppSpacing.',
  );
}
