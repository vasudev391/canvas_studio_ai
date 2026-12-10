import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/models.dart';
import '../../chat/view_model/chats_view_model.dart';

class HistoryFilter {
  const HistoryFilter({this.query = '', this.projectId, this.input, this.archived = false});
  final String query;
  final String? projectId;
  final InputKind? input;
  final bool archived;
}

class HistoryViewModel extends Notifier<HistoryFilter> {
  @override
  HistoryFilter build() => const HistoryFilter();

  void setQuery(String q) => state = HistoryFilter(query: q, projectId: state.projectId, input: state.input, archived: state.archived);
  void setProject(String? id) => state = HistoryFilter(query: state.query, projectId: id, input: state.input, archived: state.archived);
  void setInput(InputKind? k) => state = HistoryFilter(query: state.query, projectId: state.projectId, input: k, archived: state.archived);
  void toggleArchived() => state = HistoryFilter(query: state.query, projectId: state.projectId, input: state.input, archived: !state.archived);
}

final historyViewModelProvider = NotifierProvider<HistoryViewModel, HistoryFilter>(HistoryViewModel.new);

/// Chats after the filters, grouped Today / This week / Earlier.
final historyGroupsProvider = Provider<AsyncValue<List<(String, List<Chat>)>>>((ref) {
  final f = ref.watch(historyViewModelProvider);
  return ref.watch(chatsViewModelProvider).whenData((chats) {
    final q = f.query.toLowerCase();
    final list = chats.where((c) {
      if (c.archived != f.archived) return false;
      if (f.projectId != null && c.projectId != f.projectId) return false;
      if (f.input != null && c.input != f.input) return false;
      if (q.isEmpty) return true;
      return c.title.toLowerCase().contains(q) || c.messages.any((m) => m.text.toLowerCase().contains(q));
    }).toList()
      ..sort((a, b) => b.updated.compareTo(a.updated));
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final groups = <String, List<Chat>>{'Today': [], 'This week': [], 'Earlier': []};
    for (final c in list) {
      final key = c.updated.isAfter(today) ? 'Today' : now.difference(c.updated).inDays < 7 ? 'This week' : 'Earlier';
      groups[key]!.add(c);
    }
    return [for (final e in groups.entries) if (e.value.isNotEmpty) (e.key, e.value)];
  });
});
