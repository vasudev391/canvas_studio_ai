import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Reference projects and their design-system profiles.
class ProjectRepository {
  ProjectRepository(this._source);
  final StudioDataSource _source;

  Future<List<ReferenceProject>> projects() => _source.projects();
  Future<ReferenceProject> importProject({required String name, required List<Attachment> files}) => _source.importProject(name: name, files: files);
  Future<DesignProfile> designProfile(String projectId) => _source.designProfile(projectId);
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse) => _source.setWidgetReuse(projectId, widget, reuse);
  Future<void> delete(String id) => _source.deleteProject(id);
}
