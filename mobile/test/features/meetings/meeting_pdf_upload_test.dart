import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/network/api_client.dart';
import 'package:syntrace/features/meetings/data/repositories/meeting_contract_repository.dart';
import 'package:syntrace/features/meetings/presentation/widgets/meeting_pdf_input.dart';

class _Transport extends Fake implements ApiClient {
  late CancelToken token;
  late Map payload;
  @override
  Future<Response> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    ProgressCallback? onSendProgress,
  }) async {
    expect(path, '/meetings');
    expect(options?.extra?['allow_retry'], false);
    token = cancelToken!;
    payload = data as Map;
    onSendProgress!(5, 10);
    throw await token.whenCancel;
  }
}

void main() {
  for (final kind in MeetingPdfKind.values) {
    test(
      'JSON upload forwards progress and cancellation for ${kind.name}',
      () async {
        final api = _Transport();
        final token = CancelToken();
        final repo = MeetingContractRepository(api: api);
        final request = repo.create(
          projectId: 'p',
          sourceType: 'pdf',
          title: 'Agenda',
          date: DateTime(2026, 12, 18),
          pdfBase64: 'JVBERi0=',
          pdfKind: kind.value,
          cancelToken: token,
          onSendProgress: (sent, total) {
            expect(sent / total, .5);
            token.cancel();
          },
        );
        await expectLater(
          request,
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'reason',
              DioExceptionType.cancel,
            ),
          ),
        );
        expect(api.token, same(token));
        expect(api.payload['pdfKind'], kind.value);
        expect(api.payload['pdfBase64'], 'JVBERi0=');
        expect(api.payload.containsKey('text'), false);
      },
    );
  }
  testWidgets('only in-flight bytes can be cancelled', (tester) async {
    int cancels = 0;
    Widget progress(int value) => MaterialApp(
      home: Scaffold(
        body: MeetingPdfProgress(percent: value, onCancel: () => cancels++),
      ),
    );
    await tester.pumpWidget(progress(37));
    expect(find.textContaining('37%'), findsOneWidget);
    await tester.tap(find.text('Cancel upload'));
    expect(cancels, 1);
    await tester.pumpWidget(progress(100));
    expect(find.textContaining('Waiting for the server'), findsOneWidget);
    expect(find.text('Cancel upload'), findsNothing);
  });
}
