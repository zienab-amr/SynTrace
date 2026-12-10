class ApiProblemDetails {
  const ApiProblemDetails({
    required this.status,
    required this.message,
    this.code,
    this.traceId,
    this.errors = const {},
    this.retryAfter,
  });
  final int status;
  final String message;
  final String? code;
  final String? traceId;
  final Map<String, List<String>> errors;
  final Duration? retryAfter;

  static Duration? parseRetryAfter(String? raw, {DateTime? now}) {
    final seconds = int.tryParse(raw?.trim() ?? '');
    if (seconds != null && seconds >= 0) return Duration(seconds: seconds);
    // Current backend emits delta-seconds. Also support standard IMF-fixdate.
    final match = RegExp(
      r'^\w{3}, (\d{2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$',
    ).firstMatch(raw?.trim() ?? '');
    if (match == null) return null;
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final month = months.indexOf(match[2]!) + 1;
    if (month == 0) return null;
    final date = DateTime.utc(
      int.parse(match[3]!),
      month,
      int.parse(match[1]!),
      int.parse(match[4]!),
      int.parse(match[5]!),
      int.parse(match[6]!),
    );
    final delay = date.difference((now ?? DateTime.now()).toUtc());
    return delay.isNegative ? Duration.zero : delay;
  }

  factory ApiProblemDetails.fromBody(
    Object? body, {
    required int status,
    String? traceHeader,
    String? retryAfterHeader,
  }) {
    final map = body is Map ? body : const {};
    String? safe(Object? value) {
      if (value is! String) return null;
      final text = value.trim();
      if (text.isEmpty ||
          text.length > 500 ||
          text.contains('\n') ||
          text.contains('Bearer ') ||
          text.contains('.cs:line') ||
          text.contains(' at System.')) {
        return null;
      }
      return text;
    }

    final fields = <String, List<String>>{};
    final rawErrors = map['errors'];
    if (rawErrors is Map) {
      for (final entry in rawErrors.entries) {
        final key = safe(entry.key);
        final values =
            (entry.value is List ? entry.value as List : [entry.value])
                .map(safe)
                .whereType<String>()
                .toList(growable: false);
        if (key != null && values.isNotEmpty) {
          fields[key] = List.unmodifiable(values);
        }
      }
    }
    final message =
        safe(map['message']) ??
        safe(map['detail']) ??
        safe(map['title']) ??
        safe(map['error']) ??
        safe(body) ??
        (fields.isNotEmpty ? fields.values.first.first : null) ??
        (rawErrors is List && rawErrors.isNotEmpty
            ? safe(rawErrors.first)
            : null) ??
        (status == 503
            ? 'Service temporarily unavailable.'
            : 'Request failed (HTTP $status).');
    return ApiProblemDetails(
      status: status,
      message: message,
      code: safe(map['code']),
      traceId: safe(map['traceId']) ?? safe(traceHeader),
      errors: Map.unmodifiable(fields),
      retryAfter: parseRetryAfter(retryAfterHeader),
    );
  }
}
