import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/chat/data/models/chat_source_model.dart';

void main() {
  const sha = '0123456789012345678901234567890123456789';
  const url = 'https://github.com/owner/repo/blob/$sha/lib/a.dart#L2-L5';
  test('citation metadata survives list parsing and serialization', () {
    final source = ChatSourceModel.parseList([
      {
        'key': 'a',
        'url': url,
        'sourceType': 'github_file',
        'title': 'A',
        'repository': 'owner/repo',
        'commitSha': sha,
        'filePath': 'lib/a.dart',
        'startLine': 2,
        'endLine': 5,
        'sourceUpdatedAt': '2026-12-01T10:00:00Z',
      },
    ]).single;
    expect(source.sourceType, 'github_file');
    expect(source.isPreciseCodeReference, isTrue);
    expect(source.sourceUpdatedAt, DateTime.utc(2026, 12, 1, 10));
    expect(ChatSourceModel.fromJson(source.toJson()), source);
  });
  test('conflicting metadata does not become exact evidence', () {
    final source = ChatSourceModel.fromJson({
      'key': 'a',
      'url': url,
      'startLine': 3,
    });
    expect(source.metadataMatchesUrl, isFalse);
    expect(source.isPreciseCodeReference, isFalse);
  });
  test('legacy links and unsafe URLs retain existing behavior', () {
    expect(
      ChatSourceModel.fromJson({'key': 'a', 'url': url}).isPreciseCodeReference,
      isTrue,
    );
    expect(
      ChatSourceModel.fromJson({
        'key': 'a',
        'url': 'http://github.com/owner/repo',
        'sourceType': 'github_file',
        'commitSha': sha,
      }).isAvailable,
      isFalse,
    );
  });
}
