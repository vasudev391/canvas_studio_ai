import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';

class SessionState {
  const SessionState({this.user, this.busy = false, this.error});
  final UserProfile? user;
  final bool busy;
  final String? error;
  bool get signedIn => user != null;
}

/// Who is signed in. The router watches this to guard every page.
class SessionViewModel extends Notifier<SessionState> {
  @override
  SessionState build() => const SessionState();

  Future<void> signIn() async {
    if (state.busy) return;
    state = const SessionState(busy: true);
    try {
      final user = await ref.read(authRepositoryProvider).signIn();
      if (!ref.mounted) return;
      state = SessionState(user: user);
    } catch (e) {
      if (!ref.mounted) return;
      state = SessionState(error: e.toString());
    }
  }

  Future<void> signOut() async {
    await ref.read(authRepositoryProvider).signOut();
    if (ref.mounted) state = const SessionState();
  }
}

final sessionViewModelProvider = NotifierProvider<SessionViewModel, SessionState>(SessionViewModel.new);
