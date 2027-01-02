import '../../data/models/models.dart';

/// Default accounts and the default AI model for local (demo) mode, read at
/// build time so no password or key is ever in the repository:
///
///   flutter run -d chrome --dart-define-from-file=dev_accounts.env
///
/// dev_accounts.env (or .json) is git-ignored; dev_accounts.example.env shows
/// the keys. An account is created only when its password is given; the model
/// only when LLM_API_URL is given.
class DevAccounts {
  const DevAccounts({
    this.adminEmail = 'johndeo@gmail.com',
    this.adminPassword = '',
    this.userEmail = 'catdeo@gmail.com',
    this.userPassword = '',
    this.model = const DevModel(),
    this.firstAccountAdmin = false,
  });

  final String adminEmail;
  final String adminPassword;
  final String userEmail;
  final String userPassword;
  final DevModel model;

  /// FIRST_ACCOUNT_ADMIN=true (the hosted test build): with no account in this
  /// browser yet, the first one created is an active super admin. No password
  /// has to be built into the public files.
  final bool firstAccountAdmin;

  /// The same, read at build time, for the sign-in and sign-up wording.
  static const firstAccountAdminBuild = bool.fromEnvironment('FIRST_ACCOUNT_ADMIN');

  bool get any => adminPassword.isNotEmpty || userPassword.isNotEmpty;

  factory DevAccounts.fromEnvironment() => const DevAccounts(
        adminEmail: String.fromEnvironment('ADMIN_EMAIL', defaultValue: 'johndeo@gmail.com'),
        adminPassword: String.fromEnvironment('ADMIN_PASSWORD'),
        userEmail: String.fromEnvironment('USER_EMAIL', defaultValue: 'catdeo@gmail.com'),
        userPassword: String.fromEnvironment('USER_PASSWORD'),
        model: DevModel.env,
        firstAccountAdmin: firstAccountAdminBuild,
      );
}

/// The AI model everyone starts with (same keys as backend/.env).
class DevModel {
  const DevModel({
    this.displayName = 'Qwen on NJ server',
    this.provider = 'vllm',
    this.apiUrl = '',
    this.model = '',
    this.apiKey = '',
    this.readsImages = true,
  });

  final String displayName; // LLM_DISPLAY_NAME
  final String provider; // LLM_PROVIDER: vllm | ollama | lmStudio | llamaCpp | openAiCompatible
  final String apiUrl; // LLM_API_URL, e.g. http://10.0.0.5:8000/v1
  final String model; // LLM_MODEL, e.g. Qwen/Qwen2.5-VL-7B-Instruct
  final String apiKey; // LLM_API_KEY
  final bool readsImages; // LLM_READS_IMAGES (default true)

  /// The id this model is saved under on this device.
  static const id = 'env-model';

  bool get isSet => apiUrl.trim().isNotEmpty;

  factory DevModel.fromEnvironment() => env;

  static const env = DevModel(
        displayName: String.fromEnvironment('LLM_DISPLAY_NAME', defaultValue: 'Qwen on NJ server'),
        provider: String.fromEnvironment('LLM_PROVIDER', defaultValue: 'vllm'),
        apiUrl: String.fromEnvironment('LLM_API_URL'),
        model: String.fromEnvironment('LLM_MODEL'),
        apiKey: String.fromEnvironment('LLM_API_KEY'),
        readsImages: !bool.hasEnvironment('LLM_READS_IMAGES') || String.fromEnvironment('LLM_READS_IMAGES') != 'false',
      );

  /// Applies this file's values onto [p] (or a new model), keeping any other
  /// settings the person tuned in the app.
  LlmProvider apply(LlmProvider? p) {
    final kind = LlmKind.values.where((k) => k.name.toLowerCase() == provider.trim().toLowerCase()).firstOrNull ?? LlmKind.openAiCompatible;
    final base = p ?? LlmProvider.blank(kind);
    var url = apiUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return base.copyWith(id: id, name: displayName.trim().isEmpty ? 'Qwen on NJ server' : displayName.trim(), kind: kind, baseUrl: url, model: model.trim(), vision: readsImages);
  }
}
