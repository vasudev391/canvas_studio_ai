import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/studio_colors.dart';
import '../../auth/view_model/session_view_model.dart';

/// "23 / 100 this month · 4 / 20 today" under the chat box. Turns the warning
/// colour near the limit and the accent colour at it.
class UsageMeter extends ConsumerWidget {
  const UsageMeter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usage = ref.watch(myUsageProvider).value;
    if (usage == null) return const SizedBox.shrink();
    final c = StudioColors.of(context);
    final color = usage.full
        ? c.accent
        : usage.monthRatio >= 0.8 || usage.dayUsed >= usage.dayLimit * 0.8
            ? c.warning
            : c.text3;
    return Tooltip(
      message: usage.blockedMessage ?? 'Generations you have used. An admin can give you more.',
      child: Semantics(
        label: 'Usage: ${usage.meter}',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Text(usage.meter, style: mono(context, size: 11, color: color)),
        ),
      ),
    );
  }
}
