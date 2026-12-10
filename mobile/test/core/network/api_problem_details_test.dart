import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/network/models/api_problem_details.dart';

void main() {
  test('preserves status, code, trace and every validation error', () {
    final problem = ApiProblemDetails.fromBody({
      'status': 400,
      'code': 'invalid_request',
      'message': 'Invalid input',
      'traceId': 'trace-1',
      'errors': {
        'name': ['Required', 'Too short'],
      },
    }, status: 400);
    expect(problem.code, 'invalid_request');
    expect(problem.traceId, 'trace-1');
    expect(problem.errors['name'], ['Required', 'Too short']);
  });
  test('supports legacy and rate limit headers', () {
    expect(
      ApiProblemDetails.fromBody({'error': 'Legacy'}, status: 409).message,
      'Legacy',
    );
    expect(
      ApiProblemDetails.parseRetryAfter('30'),
      const Duration(seconds: 30),
    );
    expect(ApiProblemDetails.parseRetryAfter('invalid'), isNull);
  });
}
