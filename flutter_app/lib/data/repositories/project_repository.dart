import '../../services/project_scanner.dart';
import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Reference projects and their design-system profiles.
class ProjectRepository {
  ProjectRepository(this._source);
  final StudioDataSource _source;

  Future<List<ReferenceProject>> projects() => _source.projects();
  Future<ReferenceProject> save({String? id, required String name, required ProjectScan scan}) => _source.saveProject(id: id, name: name, scan: scan);
  Future<({String name, List<ProjectFile> files})> clone({required String url, required String branch, required String token}) => _source.cloneProject(url: url, branch: branch, token: token);
  Future<DesignProfile> designProfile(String projectId) => _source.designProfile(projectId);
  Future<void> setWidgetReuse(String projectId, String widget, bool reuse) => _source.setWidgetReuse(projectId, widget, reuse);
  Future<void> delete(String id) => _source.deleteProject(id);
}
