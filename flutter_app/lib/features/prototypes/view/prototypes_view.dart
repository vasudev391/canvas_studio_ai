import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../chat/view/screens_loader.dart';
import '../../../core/di/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/html_preview.dart';
import '../../../data/models/models.dart';
import '../../../services/file_service.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../projects/view_model/projects_view_model.dart';

/// Every generated screen, with a live thumbnail, full-screen view and
/// downloads (.html for the latest, .zip with every revision).
class PrototypesView extends ConsumerWidget {
  const PrototypesView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final list = ref.watch(prototypesProvider);
    final local = ref.watch(dataSourceProvider).isLocal;
    return PageBody(children: [
      const PageHeading(kicker: 'Prototypes', title: 'Generated screens', description: 'Open, present full screen, or download any screen you’ve generated.'),
      const SizedBox(height: 20),
      list.when(
        loading: () => const SkeletonLines(count: 4, height: 24),
        error: (e, _) => ErrorPanel(error: e, onRetry: () => ref.invalidate(chatsViewModelProvider)),
        data: (items) => items.isEmpty
            ? Panel(
                dashed: true,
                child: Column(children: [
                  Icon(Icons.smartphone_outlined, color: c.text2),
                  const SizedBox(height: 10),
                  Text('No screens yet. Generate one from a new chat.', style: TextStyle(color: c.text3)),
                  const SizedBox(height: 12),
                  StudioButton(label: 'New chat', kind: BtnKind.primary, onPressed: () {
                    clearReference(ref);
                    context.go(Routes.newChat);
                  }),
                ]),
              )
            : ShowMore(
                total: items.length,
                builder: (count) => GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 300, mainAxisSpacing: 16, crossAxisSpacing: 16, mainAxisExtent: 470),
                itemCount: count,
                itemBuilder: (context, i) => _ProtoCard(key: ValueKey(items[i].id), chat: items[i]),
              )),
      ),
      const SizedBox(height: 20),
      if (local)
        Text('Share links need the Studio server. Until then, download the .html or .zip and send the file.', style: TextStyle(fontSize: 12, color: c.text3, height: 1.5)),
    ]);
  }
}

class _ProtoCard extends ConsumerWidget {
  const _ProtoCard({super.key, required this.chat});
  final Chat chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final rev = chat.current!;
    final files = ref.read(fileServiceProvider);
    return Container(
      decoration: BoxDecoration(color: c.bg1, border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: 320,
          child: Stack(children: [
            Positioned.fill(
              child: ColoredBox(
                color: Colors.white,
                child: FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, alignment: Alignment.topCenter, child: SizedBox(width: 360, height: 640, child: ScreensLoader(chatId: chat.id, child: HtmlPreview(html: rev.html)))),
              ),
            ),
            // Clicks open the chat instead of reaching the thumbnail.
            Positioned.fill(child: Material(color: Colors.transparent, child: InkWell(onTap: () => context.go(Routes.chat(chat.id))))),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(chat.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
            const SizedBox(height: 3),
            Text('${ref.watch(projectNameProvider(chat.projectId))} · REV ${rev.id} · ${timeAgo(chat.updated)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: mono(context, size: 11, color: c.text3)),
            const SizedBox(height: 6),
            Row(children: [
              StudioIconButton(icon: Icons.open_in_full, tooltip: 'Full screen', size: 32, onPressed: () => context.go(Routes.preview(chat.id))),
              StudioIconButton(icon: Icons.chat_bubble_outline, tooltip: 'Open chat', size: 32, onPressed: () => context.go(Routes.chat(chat.id))),
              const Spacer(),
              StudioIconButton(
                icon: Icons.download_outlined,
                tooltip: 'Download .html',
                size: 32,
                onPressed: chat.partial ? null : () => files.saveText(fileName: '${FileService.safeName(chat.title)}_rev_${rev.id}.html', text: rev.html, mime: 'text/html'),
              ),
              StudioIconButton(icon: Icons.folder_zip_outlined, tooltip: 'Download all revisions (.zip)', size: 32, onPressed: chat.partial ? null : () => files.saveChatZip(chat)),
            ]),
          ]),
        ),
      ]),
    );
  }
}
