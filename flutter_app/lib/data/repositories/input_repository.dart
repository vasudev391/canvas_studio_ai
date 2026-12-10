import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Screenshot and SRS analysis.
class InputRepository {
  InputRepository(this._source);
  final StudioDataSource _source;

  Future<ScreenshotAnalysis> analyseScreenshot({required String projectId, required List<int> bytes, required String fileName}) =>
      _source.analyseScreenshot(projectId: projectId, bytes: bytes, fileName: fileName);

  Future<SrsAnalysis> analyseSrs({required String projectId, required List<int> bytes, required String fileName}) =>
      _source.analyseSrs(projectId: projectId, bytes: bytes, fileName: fileName);
}
