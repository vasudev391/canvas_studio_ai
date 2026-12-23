import 'package:flutter/widgets.dart';

import '../../../core/monitoring/error_reporter.dart';
import '../../../core/network/api_client.dart';
import '../../../core/widgets/common.dart';

/// Runs [start] and shows why, if the new chat couldn't be created.
Future<String?> startChat(BuildContext context, Future<String?> Function() start) async {
  try {
    return await start();
  } catch (e, st) {
    reportError(e, st);
    if (context.mounted) showStudioSnack(context, e is ApiException ? e.message : 'Couldn’t start the chat: $e');
    return null;
  }
}
