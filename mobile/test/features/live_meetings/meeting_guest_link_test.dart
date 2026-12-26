import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/data/models/meeting_guest_link.dart';

void main() {
  final validToken = 'a' * 64;

  test('parseOrigin accepts HTTPS origin without non-root path', () {
    expect(
      MeetingGuestLink.parseOrigin('https://demo.example.com')?.host,
      'demo.example.com',
    );
    expect(
      MeetingGuestLink.parseOrigin('https://demo.example.com/')?.host,
      'demo.example.com',
    );
  });

  test(
    'parseOrigin rejects non-root path, http, query, fragment, and userinfo',
    () {
      expect(
        MeetingGuestLink.parseOrigin('https://demo.example.com/web/'),
        isNull,
      );
      expect(MeetingGuestLink.parseOrigin('http://demo.example.com'), isNull);
      expect(
        MeetingGuestLink.parseOrigin('https://demo.example.com?x=1'),
        isNull,
      );
      expect(
        MeetingGuestLink.parseOrigin('https://demo.example.com#frag'),
        isNull,
      );
      expect(
        MeetingGuestLink.parseOrigin('https://user@demo.example.com'),
        isNull,
      );
      expect(MeetingGuestLink.parseOrigin(''), isNull);
    },
  );

  test('build appends /web/meeting/join with token fragment', () {
    final origin = MeetingGuestLink.parseOrigin('https://demo.example.com')!;
    expect(
      MeetingGuestLink.build(origin, validToken),
      'https://demo.example.com/web/meeting/join#token=$validToken',
    );
  });

  test('build rejects malformed token and path-bearing origin', () {
    final origin = Uri.parse('https://demo.example.com');
    expect(
      () => MeetingGuestLink.build(origin, 'short'),
      throwsFormatException,
    );
    expect(
      () => MeetingGuestLink.build(
        Uri.parse('https://demo.example.com/web/'),
        validToken,
      ),
      throwsFormatException,
    );
  });
}
