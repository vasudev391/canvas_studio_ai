import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// AI model providers: list, save, delete, choose, test.
class LlmRepository {
  LlmRepository(this._source);
  final StudioDataSource _source;

  Future<LlmSettings> settings() => _source.llmSettings();
  Future<LlmProvider> save(LlmProvider p) => _source.saveLlmProvider(p);
  Future<void> delete(String id) => _source.deleteLlmProvider(id);
  Future<void> setActive(String id) => _source.setActiveLlm(id);
  Future<LlmTestResult> test(LlmProvider p) => _source.testLlm(p);
  Future<LlmTestResult> models(LlmProvider p) => _source.listLlmModels(p);
  Future<GoogleSignIn> googleSignIn() => _source.googleSignIn();
  Future<void> startGoogleSignIn() => _source.startGoogleSignIn();
}
