import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Reference projects and their analysed design-system profiles.
class ProjectRepository {
  ProjectRepository(this._source);
  final StudioDataSource _source;

  Future<List<ReferenceProject>> projects() => _source.projects();
  Future<ReferenceProject> project(String id) => _source.project(id);
  Stream<double> importProject(String path) => _source.importProject(path);
  Future<DesignProfile> designProfile(String projectId) => _source.designProfile(projectId);
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse) => _source.setWidgetReuse(projectId, widget, reuse);
}
