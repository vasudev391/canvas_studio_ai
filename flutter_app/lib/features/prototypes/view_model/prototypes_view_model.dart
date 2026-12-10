import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../data/models/models.dart';

class PrototypesViewModel extends AsyncNotifier<List<Prototype>> {
  @override
  Future<List<Prototype>> build() => ref.read(prototypeRepositoryProvider).prototypes();

  Future<void> setAccess(String id, Access access) async {
    final updated = await ref.read(prototypeRepositoryProvider).setAccess(id, access);
    if (!ref.mounted) return;
    state = AsyncData([for (final p in state.value ?? const <Prototype>[]) p.id == id ? updated : p]);
  }
}

final prototypesViewModelProvider = AsyncNotifierProvider<PrototypesViewModel, List<Prototype>>(PrototypesViewModel.new);

/// Which prototype the share panel shows (null = first).
class SharingViewModel extends Notifier<String?> {
  @override
  String? build() => null;
  void open(String? id) => state = id;
}

final sharingIdProvider = NotifierProvider<SharingViewModel, String?>(SharingViewModel.new);
