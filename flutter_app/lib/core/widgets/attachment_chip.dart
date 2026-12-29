import 'package:flutter/material.dart';

import '../../data/models/models.dart';
import '../theme/studio_colors.dart';
import 'common.dart';

IconData iconForAttachment(Attachment a) => switch (a.extension) {
      'pdf' => Icons.picture_as_pdf_outlined,
      'doc' || 'docx' || 'odt' || 'rtf' => Icons.description_outlined,
      'xls' || 'xlsx' || 'ods' || 'csv' => Icons.table_chart_outlined,
      'ppt' || 'pptx' || 'odp' => Icons.slideshow_outlined,
      'html' || 'htm' || 'dart' || 'js' || 'ts' || 'json' || 'xml' => Icons.code,
      'zip' => Icons.folder_zip_outlined,
      _ => a.kind == AttachmentKind.image ? Icons.image_outlined : Icons.insert_drive_file_outlined,
    };

/// A file as a chip: thumbnail or icon, name, size, and optional
/// remove / download buttons. A warning dot shows when [Attachment.note] is set.
class AttachmentChip extends StatelessWidget {
  const AttachmentChip({super.key, required this.file, this.onRemove, this.onDownload, this.dense = false});
  final Attachment file;
  final VoidCallback? onRemove;
  final VoidCallback? onDownload;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = StudioColors.of(context);
    final thumb = file.loading
        ? SizedBox.square(
            key: ValueKey('loading ${file.name}'),
            dimension: dense ? 28 : 36,
            child: Padding(padding: EdgeInsets.all(dense ? 6 : 8), child: CircularProgressIndicator(strokeWidth: 2, color: c.accent, semanticsLabel: 'Reading ${file.name}')),
          )
        : file.kind == AttachmentKind.image && file.bytes != null && file.extension != 'svg'
        ? ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Image.memory(file.bytes!, width: dense ? 28 : 36, height: dense ? 28 : 36, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => Icon(iconForAttachment(file), size: 18, color: c.text2)),
          )
        : Container(
            width: dense ? 28 : 36,
            height: dense ? 28 : 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: c.bg0, borderRadius: BorderRadius.circular(4)),
            child: Icon(iconForAttachment(file), size: 18, color: c.text2),
          );
    final detail = file.loading ? 'Reading… ${file.sizeLabel}' : file.note ?? (file.kind == AttachmentKind.document ? '${file.sizeLabel} · text read' : file.sizeLabel);
    return Tooltip(
      message: file.note ?? file.name,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 240),
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
        decoration: BoxDecoration(color: c.bg2, border: Border.all(color: file.note != null ? c.warning.withAlpha(140) : c.line), borderRadius: BorderRadius.circular(6)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          thumb,
          const SizedBox(width: 8),
          Flexible(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
              Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, size: 10, color: file.note != null ? c.warning : c.text3)),
            ]),
          ),
          if (onDownload != null && file.bytes != null) StudioIconButton(icon: Icons.download_outlined, tooltip: 'Download ${file.name}', size: 26, onPressed: onDownload),
          if (onRemove != null) StudioIconButton(icon: Icons.close, tooltip: 'Remove ${file.name}', size: 26, onPressed: onRemove),
        ]),
      ),
    );
  }
}
