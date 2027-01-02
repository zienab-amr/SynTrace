import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/meetings/presentation/widgets/meeting_pdf_input.dart';

import 'package:syntrace/features/meetings/presentation/widgets/original_pdf_page.dart';

void main() {
  testWidgets('evidence opens directly on the selected page and can retry', (
    tester,
  ) async {
    final calls = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: OriginalPdfPage(
          initial: 2,
          count: 3,
          load: (page) async {
            calls.add(page);
            throw StateError('unavailable');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Page 2 of 3'), findsOneWidget);
    await tester.tap(find.text('Page unavailable. Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Previous page'));
    await tester.pumpAndSettle();
    expect(calls, [2, 2, 1]);
  });
  test(
    'PDF selection checks signatures, limits and truncated streams',
    () async {
      final data = ascii.encode('%PDF-1.7');
      final chunks = Stream.fromIterable([data.sublist(0, 3), data.sublist(3)]);
      expect(await readMeetingPdf(chunks, data.length), data);
      for (final size in [
        0,
        data.length - 1,
        data.length + 1,
        maxMeetingPdfBytes + 1,
      ]) {
        await expectLater(
          readMeetingPdf(Stream.value(data), size),
          throwsFormatException,
        );
      }
      await expectLater(
        readMeetingPdf(Stream.value(ascii.encode('hello')), 5),
        throwsFormatException,
      );
    },
  );

  testWidgets(
    'PDF controls fit a phone and support selecting and removing a document',
    (tester) async {
      var kind = MeetingPdfKind.clientDocument;
      String? name;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 320,
                child: StatefulBuilder(
                  builder: (_, update) => MeetingPdfInput(
                    kind: kind,
                    fileName: name,
                    busy: false,
                    onChange: (value) => update(() => kind = value),
                    onPick: () => update(() => name = 'اجتماع العميل.pdf'),
                    onRemove: () => update(() => name = null),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Meeting transcript'));
      await tester.pump();
      expect(kind.value, 'transcript');
      await tester.tap(find.text('Choose PDF'));
      await tester.pump();
      expect(find.text('اجتماع العميل.pdf'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove PDF'));
      await tester.pump();
      expect(find.text('Choose PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('review flags pages read by OCR and missing pages', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MeetingPdfSummary({
            'pdfKind': 'client_document',
            'pageCount': 5,
            'ocrPages': [2, 3],
            'unreadablePages': [4],
          }),
        ),
      ),
    );
    expect(find.textContaining('2, 3'), findsOneWidget);
    expect(find.textContaining('unreadable pages: 4'), findsOneWidget);
  });
}
