import '../models/models.dart';
import '../sources/studio_data_source.dart';

/// Saved prototypes and their sharing settings.
class PrototypeRepository {
  PrototypeRepository(this._source);
  final StudioDataSource _source;

  Future<List<Prototype>> prototypes() => _source.prototypes();
  Future<Prototype> setAccess(String id, Access access, {List<String>? people}) => _source.setAccess(id, access, people: people);
}
