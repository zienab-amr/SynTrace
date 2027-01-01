import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/live_meetings/presentation/controllers/meeting_finalization_poll.dart';

void main() {
  testWidgets('losing the watch replaces the long timer and backs off', (
    tester,
  ) async {
    var reads = 0;
    final poll = MeetingFinalizationPoll(() => reads++);
    poll.schedule(watching: true);
    await tester.pump(const Duration(seconds: 1));
    poll.schedule(watching: false);
    await tester.pump(const Duration(milliseconds: 1999));
    expect(reads, 0);
    await tester.pump(const Duration(milliseconds: 1));
    expect(reads, 1);
    poll.schedule(watching: false);
    await tester.pump(const Duration(seconds: 2));
    expect(reads, 2);
    poll.schedule(watching: false);
    await tester.pump(const Duration(seconds: 4));
    expect(reads, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 3);
    await tester.pump(const Duration(seconds: 20));
    expect(reads, 3);
  });

  testWidgets('watch recovery, read failure and cancellation are bounded', (
    tester,
  ) async {
    var reads = 0;
    final poll = MeetingFinalizationPoll(() => reads++);
    poll.schedule(watching: false);
    poll.schedule(watching: true);
    await tester.pump(const Duration(seconds: 19));
    expect(reads, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 1);
    poll.schedule(watching: true, failedRead: true);
    await tester.pump(const Duration(seconds: 5));
    expect(reads, 2);
    poll.schedule(watching: false);
    poll.cancel();
    await tester.pump(const Duration(seconds: 21));
    expect(reads, 2);
  });
}
