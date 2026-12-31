import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../admin/view_model/admin_view_model.dart';
import '../../ai_model/view_model/ai_model_view_model.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../collab/view_model/collab_view_models.dart';
import '../../history/view_model/history_view_model.dart';
import '../../inputs/view_model/inputs_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';
import '../../welcome/view_model/welcome_view_model.dart';
import '../../workspace/view_model/notices_view_model.dart';
import '../../workspace/view_model/workspace_view_model.dart';

/// Forgets everything loaded or typed by the person who was signed in.
///
/// Any provider that keeps a person's data after its page closes belongs in
/// this list (autoDispose ones clear themselves). Lists are emptied before
/// they are invalidated, because Riverpod shows the old value while it loads
/// the new one.
void forgetAccountData(Ref ref) {
  if (ref.read(chatsViewModelProvider.exists)) ref.read(chatsViewModelProvider.notifier).forget();
  if (ref.read(projectsViewModelProvider.exists)) ref.read(projectsViewModelProvider.notifier).forget();
  if (ref.read(stylesViewModelProvider.exists)) ref.read(stylesViewModelProvider.notifier).forget();
  if (ref.read(aiModelsViewModelProvider.exists)) ref.read(aiModelsViewModelProvider.notifier).forget();
  if (ref.read(srsViewModelProvider.exists)) ref.read(srsViewModelProvider.notifier).reset();
  ref
    ..invalidate(chatsViewModelProvider)
    ..invalidate(projectsViewModelProvider)
    ..invalidate(stylesViewModelProvider)
    ..invalidate(aiModelsViewModelProvider)
    ..invalidate(srsViewModelProvider)
    ..invalidate(activeProjectIdProvider)
    ..invalidate(activeStyleIdProvider)
    ..invalidate(screenshotViewModelProvider)
    ..invalidate(welcomeViewModelProvider)
    ..invalidate(workspaceViewModelProvider)
    ..invalidate(noticesProvider)
    ..invalidate(previewSettingsProvider)
    ..invalidate(historyViewModelProvider)
    ..invalidate(overviewDaysProvider)
    ..invalidate(usersFilterProvider);
}
