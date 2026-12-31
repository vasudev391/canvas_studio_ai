import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/ai_model/view/ai_model_editor_view.dart';
import '../../features/admin/view/admin_errors_view.dart';
import '../../features/admin/view/admin_lists_views.dart';
import '../../features/admin/view/admin_overview_view.dart';
import '../../features/admin/view/admin_settings_views.dart';
import '../../features/admin/view/admin_shell.dart';
import '../../features/admin/view/admin_user_detail_view.dart';
import '../../features/admin/view/admin_users_view.dart';
import '../../features/ai_model/view/ai_model_help_view.dart';
import '../../features/ai_model/view/ai_models_view.dart';
import '../../features/analysis/view/analysis_view.dart';
import '../../features/auth/view/change_password_view.dart';
import '../../features/auth/view/login_view.dart';
import '../../features/auth/view/sign_up_view.dart';
import '../../features/auth/view_model/session_view_model.dart';
import '../../features/collab/view/shared_views.dart';
import '../../features/collab/view/styles_view.dart';
import '../../features/history/view/history_view.dart';
import '../../features/inputs/view/screenshot_view.dart';
import '../../features/inputs/view/srs_view.dart';
import '../../features/preview/view/preview_view.dart';
import '../../features/projects/view/projects_view.dart';
import '../../features/prototypes/view/prototypes_view.dart';
import '../../features/settings/view/settings_view.dart';
import '../../features/shell/view/app_shell.dart';
import '../../features/versions/view/versions_view.dart';
import '../../features/welcome/view/welcome_view.dart';
import '../../features/workspace/view/workspace_view.dart';
import 'routes.dart';

/// Smooth fade + small lift between pages (all platforms).
CustomTransitionPage<void> _page(GoRouterState state, Widget child) => CustomTransitionPage<void>(
      key: state.pageKey,
      child: child,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 160),
      transitionsBuilder: (context, a, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.015), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    );

final routerProvider = Provider<GoRouter>((ref) {
  // Re-run redirects whenever sign-in state changes.
  final refresh = ValueNotifier<bool>(false);
  ref.listen(sessionViewModelProvider.select((s) => (s.signedIn, s.isAdmin)), (_, v) => refresh.value = !refresh.value);
  ref.onDispose(refresh.dispose);

  final router = GoRouter(
    initialLocation: Routes.newChat,
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionViewModelProvider);
      final atLogin = state.matchedLocation == Routes.login || state.matchedLocation == Routes.signUp;
      if (!session.signedIn && state.matchedLocation == Routes.signUp) return null;
      if (!session.signedIn && session.someoneLeft) return state.uri.toString() == Routes.login ? null : Routes.login;
      if (!session.signedIn) return atLogin ? null : '${Routes.login}?from=${Uri.encodeComponent(state.uri.toString())}';
      final from = state.uri.queryParameters['from'];
      if (atLogin) return session.openAdmin ? Routes.admin : (session.someoneLeft ? Routes.newChat : from ?? Routes.newChat);
      final adminPage = state.matchedLocation == Routes.admin || state.matchedLocation.startsWith('${Routes.admin}/');
      if (adminPage && !session.isAdmin) return Routes.newChat;
      return null;
    },
    errorBuilder: (context, state) => _NotFound(path: state.uri.toString()),
    routes: [
      GoRoute(path: Routes.login, pageBuilder: (c, s) => _page(s, const LoginView())),
      GoRoute(path: Routes.signUp, pageBuilder: (c, s) => _page(s, const SignUpView())),
      GoRoute(path: '/', redirect: (_, __) => Routes.newChat),
      GoRoute(path: Routes.changePassword, pageBuilder: (c, s) => _page(s, const ChangePasswordView())),
      ShellRoute(
        builder: (context, state, child) => AdminShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: Routes.admin, pageBuilder: (c, s) => _page(s, const AdminOverviewView())),
          GoRoute(path: Routes.adminUsers, pageBuilder: (c, s) => _page(s, const AdminUsersView()), routes: [
            GoRoute(path: ':userId', pageBuilder: (c, s) => _page(s, AdminUserDetailView(userId: s.pathParameters['userId']!))),
          ]),
          GoRoute(path: Routes.adminPrompts, pageBuilder: (c, s) => _page(s, const AdminPromptsView())),
          GoRoute(path: Routes.adminProjects, pageBuilder: (c, s) => _page(s, const AdminProjectsView())),
          GoRoute(path: Routes.adminDesigns, pageBuilder: (c, s) => _page(s, const AdminDesignsView())),
          GoRoute(path: Routes.adminLimits, pageBuilder: (c, s) => _page(s, const AdminLimitsView())),
          GoRoute(path: Routes.adminAudit, pageBuilder: (c, s) => _page(s, const AdminAuditView())),
          GoRoute(path: Routes.adminErrors, pageBuilder: (c, s) => _page(s, const AdminErrorsView())),
          GoRoute(path: Routes.adminSettings, pageBuilder: (c, s) => _page(s, const AdminSettingsView())),
        ],
      ),
      // Full-screen prototype: outside the shell, no side panels.
      GoRoute(path: '/chat/:id/preview', pageBuilder: (c, s) => _page(s, PreviewView(chatId: s.pathParameters['id']!))),
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: Routes.newChat, pageBuilder: (c, s) => _page(s, const WelcomeView()), routes: [
            GoRoute(path: 'screenshot', pageBuilder: (c, s) => _page(s, const ScreenshotView())),
            GoRoute(path: 'srs', pageBuilder: (c, s) => _page(s, const SrsView())),
          ]),
          GoRoute(path: '/chat/:id', pageBuilder: (c, s) => _page(s, WorkspaceView(chatId: s.pathParameters['id']!)), routes: [
            GoRoute(path: 'versions', pageBuilder: (c, s) => _page(s, VersionsView(chatId: s.pathParameters['id']!))),
          ]),
          GoRoute(path: Routes.projects, pageBuilder: (c, s) => _page(s, ProjectsView(chatId: s.uri.queryParameters['chat'])), routes: [
            GoRoute(path: ':projectId', pageBuilder: (c, s) => _page(s, AnalysisView(projectId: s.pathParameters['projectId']!, chatId: s.uri.queryParameters['chat']))),
          ]),
          GoRoute(path: Routes.prototypes, pageBuilder: (c, s) => _page(s, const PrototypesView())),
          GoRoute(path: Routes.history, pageBuilder: (c, s) => _page(s, const HistoryView())),
          GoRoute(path: Routes.styles, pageBuilder: (c, s) => _page(s, const StylesView())),
          GoRoute(path: Routes.shared, pageBuilder: (c, s) => _page(s, const SharedWithMeView()), routes: [
            GoRoute(path: ':id', pageBuilder: (c, s) => _page(s, SharedChatView(chatId: s.pathParameters['id']!))),
          ]),
          GoRoute(path: Routes.settings, pageBuilder: (c, s) => _page(s, const SettingsView()), routes: [
            GoRoute(path: 'ai-model', pageBuilder: (c, s) => _page(s, const AiModelsView()), routes: [
              GoRoute(path: 'help', pageBuilder: (c, s) => _page(s, const AiModelHelpView())),
              GoRoute(path: ':id', pageBuilder: (c, s) => _page(s, AiModelEditorView(providerId: s.pathParameters['id']!))),
            ]),
          ]),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class _NotFound extends StatelessWidget {
  const _NotFound({required this.path});
  final String path;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Nothing at $path'),
            const SizedBox(height: 12),
            TextButton(onPressed: () => context.go(Routes.newChat), child: const Text('Go to a new chat')),
          ]),
        ),
      );
}
