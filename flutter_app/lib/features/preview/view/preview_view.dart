import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../chat/view/screens_loader.dart';
import '../../../core/di/providers.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/studio_colors.dart';
import '../../../core/widgets/common.dart';
import '../../../core/widgets/html_preview.dart';
import '../../../services/file_service.dart';
import '../../chat/view_model/chats_view_model.dart';
import '../../workspace/view_model/workspace_view_model.dart';

/// Full-screen interactive prototype. Esc goes back to the workspace.
class PreviewView extends ConsumerWidget {
  const PreviewView({super.key, required this.chatId});
  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = StudioColors.of(context);
    final rev = ref.watch(shownRevisionProvider(chatId));
    final chat = ref.watch(chatByIdProvider(chatId));
    final settings = ref.watch(previewSettingsProvider);
    void exit() => context.go(Routes.chat(chatId));

    final dev = settings.device.size;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): exit},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: const Color(0xFF0B0D10),
          body: SafeArea(
            child: Column(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  StudioButton(label: 'Exit full screen', icon: Icons.close, dense: true, onPressed: exit, tooltip: 'Esc'),
                  Segmented<PreviewDevice>(values: PreviewDevice.values, selected: settings.device, label: (d) => d.label, onChanged: ref.read(previewSettingsProvider.notifier).setDevice),
                  Text('${chat?.title ?? ''} · REV ${rev?.id ?? '—'}', style: mono(context, color: c.text3)),
                  if (chat != null && rev != null && !chat.partial)
                    StudioButton(
                      label: 'Download',
                      icon: Icons.download_outlined,
                      dense: true,
                      onPressed: () => ref.read(fileServiceProvider).saveText(fileName: '${FileService.safeName(chat.title)}_rev_${rev.id}.html', text: rev.html, mime: 'text/html'),
                    ),
                ]),
              ),
              Expanded(
                child: rev == null
                    ? Center(child: Text('Nothing generated yet.', style: TextStyle(color: c.text3)))
                    : Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 250),
                              curve: Curves.easeOutCubic,
                              width: dev.width,
                              height: dev.height,
                              decoration: BoxDecoration(
                                color: Colors.white,
                                border: Border.all(color: const Color(0xFF23272D), width: 7),
                                borderRadius: BorderRadius.circular(settings.device == PreviewDevice.mobile ? 30 : 10),
                                boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 40, offset: Offset(0, 16))],
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ScreensLoader(chatId: chatId, child: HtmlPreview(html: rev.html)),
                            ),
                          ),
                        ),
                      ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
