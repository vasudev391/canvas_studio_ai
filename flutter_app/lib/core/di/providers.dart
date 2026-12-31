import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/llm_repository.dart';
import '../../data/repositories/project_repository.dart';
import '../../data/repositories/collab_repository.dart';
import '../../data/sources/admin_data_source.dart';
import '../../data/sources/collab_data_source.dart';
import '../../data/sources/http_collab_data_source.dart';
import '../../data/sources/http_admin_data_source.dart';
import '../../data/sources/http_studio_data_source.dart';
import '../../data/sources/llm_probe.dart';
import '../../data/sources/local_studio_data_source.dart';
import '../../data/sources/studio_data_source.dart';
import '../../services/attention.dart';
import '../../services/file_drop.dart';
import '../../services/file_service.dart';
import '../../services/leave_guard.dart';
import '../../services/llm_client.dart';
import '../../services/project_folder.dart';
import '../config/app_config.dart';
import '../network/api_client.dart';
import '../network/token_store.dart';
import '../storage/tab_storage.dart';

/// Dependency injection.
///
/// Every service is a Riverpod provider, built once and handed to whoever
/// asks with `ref.watch(...)`. To swap one (a fake model in tests, another
/// server), override it in `ProviderScope(overrides: [...])` — no other code
/// changes. Order: config → http → clients → data source → repositories →
/// ViewModels (in each feature's view_model folder).

final appConfigProvider = Provider<AppConfig>((ref) => AppConfig.fromEnvironment());

/// Choices kept on this device, also after the browser is closed.
final deviceStorageProvider = Provider<TabStorage>((ref) => openDeviceStorage());

final tokenStoreProvider = Provider<TokenStore>((ref) => TokenStore(openTabStorage()));

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(client: ref.watch(httpClientProvider), config: ref.watch(appConfigProvider), tokens: ref.watch(tokenStoreProvider));
});

/// Calls the model server (OpenAI-compatible) directly, in local mode.
final llmClientProvider = Provider<LlmClient>((ref) => LlmClient(ref.watch(httpClientProvider)));

/// Project folders on this person's computer (tests put a fake one here).
final projectFoldersProvider = Provider<ProjectFolders>((ref) => openProjectFolders());

/// Files dragged onto the window.
final fileDropsProvider = Provider<FileDrops>((ref) {
  final drops = FileDrops();
  final stop = listenForFiles(drops);
  ref.onDispose(() {
    stop();
    drops.dispose();
  });
  return drops;
});

/// Asks before the page is closed while the AI works.
final leaveGuardProvider = Provider<LeaveGuard>((ref) {
  final guard = LeaveGuard();
  ref.onDispose(watchLeaving(guard));
  return guard;
});

/// Browser notifications and the sound (tests put a fake one here).
final attentionProvider = Provider<Attention>((ref) => openAttention());

final fileServiceProvider = Provider<FileService>((ref) => FileService());

/// Local mode (default): data on this device, model called directly.
/// Server mode (USE_MOCK=false): everything goes through the backend.
final dataSourceProvider = Provider<StudioDataSource>((ref) {
  final config = ref.watch(appConfigProvider);
  return config.localMode
      ? LocalStudioDataSource(llm: ref.watch(llmClientProvider), probe: LlmProbe(ref.watch(httpClientProvider)))
      : HttpStudioDataSource(ref.watch(apiClientProvider), ref.watch(tokenStoreProvider));
});

/// The admin panel's data: the demo store in local mode, the backend otherwise.
final adminDataSourceProvider = Provider<AdminDataSource>((ref) {
  final source = ref.watch(dataSourceProvider);
  return source is LocalStudioDataSource ? source.accounts : HttpAdminDataSource(ref.watch(apiClientProvider));
});

/// Styles, sharing and comments: the demo store in local mode, the backend otherwise.
final collabDataSourceProvider = Provider<CollabDataSource>((ref) {
  final source = ref.watch(dataSourceProvider);
  return source is LocalStudioDataSource ? source.collab : HttpCollabDataSource(ref.watch(apiClientProvider));
});

final authRepositoryProvider = Provider((ref) => AuthRepository(ref.watch(dataSourceProvider), ref.watch(tokenStoreProvider)));
final projectRepositoryProvider = Provider((ref) => ProjectRepository(ref.watch(dataSourceProvider)));
final chatRepositoryProvider = Provider((ref) => ChatRepository(ref.watch(dataSourceProvider)));
final collabRepositoryProvider = Provider((ref) => CollabRepository(ref.watch(collabDataSourceProvider)));
final llmRepositoryProvider = Provider((ref) => LlmRepository(ref.watch(dataSourceProvider)));
