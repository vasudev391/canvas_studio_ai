import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../data/models/models.dart';
import '../../../services/file_drop.dart';

/// A page with a chat box: files dropped on the window are attached there.
class FileDropArea extends ConsumerStatefulWidget {
  const FileDropArea({super.key, required this.onFiles, required this.child});
  final void Function(List<Attachment>) onFiles;
  final Widget child;
  @override
  ConsumerState<FileDropArea> createState() => _FileDropAreaState();
}

class _FileDropAreaState extends ConsumerState<FileDropArea> {
  late final FileDrops _drops = ref.read(fileDropsProvider);
  late final DropHandler _page = _dropped;

  @override
  void initState() {
    super.initState();
    _drops.add(_page);
  }

  @override
  void dispose() {
    _drops.remove(_page);
    super.dispose();
  }

  Future<void> _dropped(List<DroppedFile> dropped, int folders) async {
    final (:files, :unreadable) = await ref.read(fileServiceProvider).readDropped(dropped);
    if (!mounted) return;
    if (files.isNotEmpty) widget.onFiles(files);
    final problems = [
      if (unreadable.isNotEmpty) 'Couldn’t open ${unreadable.join(', ')}.',
      if (folders > 0) 'A folder can’t be attached. For a whole Flutter project, use Add project.',
    ];
    if (problems.isNotEmpty) showStudioSnack(context, problems.join(' '));
  }

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    return Stack(fit: StackFit.expand, children: [
      widget.child,
      ListenableBuilder(
        listenable: _drops,
        builder: (context, _) => !_drops.draggingTo(_page)
            ? const SizedBox.shrink()
            : IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: c.bg0.withAlpha(235), border: Border.all(color: c.accent, width: 2), borderRadius: BorderRadius.circular(12)),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.file_download_outlined, size: 32, color: c.accent),
                    const SizedBox(height: 10),
                    const Text('Drop files here', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text('Screenshots, Excel, Word, PDF and more', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: c.text2)),
                  ]),
                ),
              ),
      ),
    ]);
  }
}
