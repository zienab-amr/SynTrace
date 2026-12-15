import 'package:dio/dio.dart';

import 'requirement_graph_models.dart';
import 'traceability_repository.dart';

class RequirementGraphRepository {
  RequirementGraphRepository({TraceabilityRepository? repository})
    : _repository = repository ?? TraceabilityRepository();

  final TraceabilityRepository _repository;

  static const supportedSections = {
    'all',
    'versions',
    'jira',
    'github',
    'testing',
    'defects',
    'delivery',
    'hierarchy',
  };

  Future<RequirementGraph> load({
    required String projectId,
    required String requirementId,
    required CancelToken cancelToken,
    String section = 'all',
    int offset = 0,
    int limit = 20,
    int depth = 2,
    String? expectedGraphRevision,
  }) async {
    if (!supportedSections.contains(section) ||
        offset < 0 ||
        offset > 2147483547 ||
        limit < 1 ||
        limit > 50 ||
        depth < 1 ||
        depth > 5 ||
        ((section == 'all' || section == 'hierarchy') && offset != 0) ||
        (offset > 0 && expectedGraphRevision == null)) {
      throw ArgumentError('Invalid graph query.');
    }

    final response = await _repository.request(
      '${TraceabilityRepository.requirementPath(requirementId)}/graph',
      projectId,
      cancelToken,
      query: {
        'section': section,
        'offset': offset,
        'limit': limit,
        'depth': depth,
        if (expectedGraphRevision != null)
          'expectedGraphRevision': expectedGraphRevision,
      },
    );

    final graph = RequirementGraph.fromJson(response);

    if (graph.projectId != projectId ||
        graph.requirementId.toLowerCase() != requirementId.toLowerCase()) {
      throw const FormatException('Unexpected graph scope.');
    }

    if (expectedGraphRevision != null &&
        graph.graphRevision != expectedGraphRevision) {
      throw const TraceabilityFailure('Graph changed. Reload required.', 409);
    }

    return graph;
  }
}
