class RequirementMatrixPage {
  final String projectId;
  final List<RequirementMatrixRow> items;
  final int offset, limit, total;
  final int? nextOffset;
  final DateTime calculatedAtUtc;

  const RequirementMatrixPage({
    required this.projectId,
    required this.items,
    required this.offset,
    required this.limit,
    required this.total,
    required this.nextOffset,
    required this.calculatedAtUtc,
  });

  factory RequirementMatrixPage.fromJson(Map<String, dynamic> json) {
    final offset = json['offset'] as int;
    final next = json['nextOffset'] as int?;
    if (offset < 0 || (next != null && next <= offset)) {
      throw const FormatException('Invalid matrix pagination');
    }
    return RequirementMatrixPage(
      projectId: json['projectId'] as String,
      items: (json['items'] as List)
          .map(
            (e) => RequirementMatrixRow.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(growable: false),
      offset: offset,
      limit: json['limit'] as int,
      total: json['total'] as int,
      nextOffset: next,
      calculatedAtUtc: DateTime.parse(json['calculatedAtUtc'] as String),
    );
  }
}

class RequirementMatrixRow {
  final String requirementId,
      evidenceId,
      sourceId,
      sourceKind,
      sourceTitle,
      requirement;
  final int sourceVersion;
  final DateTime? approvedAtUtc;
  final MatrixJira jira;
  final MatrixGitHub github;
  final MatrixTesting testing;
  final String deliveryEvaluationState;
  final MatrixDecision? latestRecordedDecision;
  const RequirementMatrixRow({
    required this.requirementId,
    required this.evidenceId,
    required this.sourceId,
    required this.sourceKind,
    required this.sourceTitle,
    required this.requirement,
    required this.sourceVersion,
    required this.approvedAtUtc,
    required this.jira,
    required this.github,
    required this.testing,
    required this.deliveryEvaluationState,
    required this.latestRecordedDecision,
  });
  factory RequirementMatrixRow.fromJson(Map<String, dynamic> j) =>
      RequirementMatrixRow(
        requirementId: j['requirementId'] as String,
        evidenceId: j['evidenceId'] as String,
        sourceId: j['sourceId'] as String,
        sourceKind: j['sourceKind'].toString(),
        sourceTitle: j['sourceTitle'] as String,
        requirement: j['requirement'] as String,
        sourceVersion: j['sourceVersion'] as int,
        approvedAtUtc: _date(j['approvedAtUtc']),
        jira: MatrixJira.fromJson(_map(j['jira'])),
        github: MatrixGitHub.fromJson(_map(j['github'])),
        testing: MatrixTesting.fromJson(_map(j['testing'])),
        deliveryEvaluationState: j['deliveryEvaluationState'] as String,
        latestRecordedDecision:
            j['deliveryEvaluationState'] == 'restricted' ||
                j['latestRecordedDecision'] == null
            ? null
            : MatrixDecision.fromJson(_map(j['latestRecordedDecision'])),
      );
}

Map<String, dynamic> _map(Object? v) => Map<String, dynamic>.from(v as Map);
DateTime? _date(Object? v) => v == null ? null : DateTime.parse(v as String);

class MatrixJira {
  final String state;
  final int? linkedWorkItems,
      doneWorkItems,
      openWorkItems,
      unknownWorkItemStatus,
      unclassifiedIssues,
      linkedDefects,
      openDefects,
      closedInJiraDefects,
      unknownDefectStatus,
      needsReviewLinks;
  MatrixJira.fromJson(Map<String, dynamic> j)
    : state = j['state'] as String,
      linkedWorkItems = _visible(j, 'linkedWorkItems'),
      doneWorkItems = _visible(j, 'doneWorkItems'),
      openWorkItems = _visible(j, 'openWorkItems'),
      unknownWorkItemStatus = _visible(j, 'unknownWorkItemStatus'),
      unclassifiedIssues = _visible(j, 'unclassifiedIssues'),
      linkedDefects = _visible(j, 'linkedDefects'),
      openDefects = _visible(j, 'openDefects'),
      closedInJiraDefects = _visible(j, 'closedInJiraDefects'),
      unknownDefectStatus = _visible(j, 'unknownDefectStatus'),
      needsReviewLinks = _visible(j, 'needsReviewLinks');
}

int? _visible(Map<String, dynamic> j, String key) =>
    j['state'] == 'available' || j['state'] == 'partial'
    ? j[key] as int?
    : null;

class MatrixGitHub {
  final String state;
  final bool canReadActivity, canReadCode;
  final int? confirmedCommits,
      confirmedPullRequests,
      confirmedFiles,
      needsReviewLinks;
  MatrixGitHub.fromJson(Map<String, dynamic> j)
    : state = j['state'] as String,
      canReadActivity = j['canReadActivity'] == true,
      canReadCode = j['canReadCode'] == true,
      confirmedCommits = j['canReadActivity'] == true
          ? _visible(j, 'confirmedCommits')
          : null,
      confirmedPullRequests = j['canReadActivity'] == true
          ? _visible(j, 'confirmedPullRequests')
          : null,
      confirmedFiles = j['canReadCode'] == true
          ? _visible(j, 'confirmedFiles')
          : null,
      needsReviewLinks =
          j['canReadActivity'] == true || j['canReadCode'] == true
          ? _visible(j, 'needsReviewLinks')
          : null;
}

class MatrixTesting {
  final int currentCases,
      priorRevisionCases,
      executedCases,
      reportedPassed,
      reportedFailed,
      blocked,
      notExecuted,
      unknownOutcome;
  final num? executionCoveragePercent, reportedPassCoveragePercent;
  final String state, evidenceType;
  MatrixTesting.fromJson(Map<String, dynamic> j)
    : currentCases = j['currentCases'] as int,
      priorRevisionCases = j['priorRevisionCases'] as int,
      executedCases = j['executedCases'] as int,
      reportedPassed = j['reportedPassed'] as int,
      reportedFailed = j['reportedFailed'] as int,
      blocked = j['blocked'] as int,
      notExecuted = j['notExecuted'] as int,
      unknownOutcome = j['unknownOutcome'] as int,
      executionCoveragePercent = j['executionCoveragePercent'] as num?,
      reportedPassCoveragePercent = j['reportedPassCoveragePercent'] as num?,
      state = j['state'] as String,
      evidenceType = j['evidenceType'] as String? ?? 'manualReported';
}

class MatrixDecision {
  final String decisionId, decision, evidenceId;
  final int sourceVersion;
  final DateTime reviewedAtUtc;
  final bool matchesCurrentRequirementRevision;
  MatrixDecision.fromJson(Map<String, dynamic> j)
    : decisionId = j['decisionId'] as String,
      decision = j['decision'] as String,
      evidenceId = j['evidenceId'] as String,
      sourceVersion = j['sourceVersion'] as int,
      reviewedAtUtc = DateTime.parse(j['reviewedAtUtc'] as String),
      matchesCurrentRequirementRevision =
          j['matchesCurrentRequirementRevision'] == true;
}
