import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/common.dart';
import '../view_model/session_view_model.dart';

/// Log out, in the top bar of every page. [compact]: only the icon.
class LogOutButton extends ConsumerWidget {
  const LogOutButton({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void logOut() => ref.read(sessionViewModelProvider.notifier).signOut();
    return compact
        ? StudioIconButton(icon: Icons.logout, tooltip: 'Log out', onPressed: logOut)
        : StudioButton(label: 'Log out', icon: Icons.logout, kind: BtnKind.ghost, dense: true, tooltip: 'Log out', onPressed: logOut);
  }
}
