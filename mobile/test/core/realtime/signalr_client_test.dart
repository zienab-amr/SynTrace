import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/core/realtime/signalr_client.dart';
import 'package:syntrace/core/realtime/signalr_config.dart';

void main() {
  group('SignalRClient.shouldSendNgrokSkipHeader', () {
    test('returns true for ngrok hosted domains', () {
      expect(
        SignalRClient.shouldSendNgrokSkipHeader(
          'https://jackeline-cibarious-supergallantly.ngrok-free.dev/hubs/notifications',
        ),
        isTrue,
      );
      expect(
        SignalRClient.shouldSendNgrokSkipHeader(
          'https://demo.ngrok-free.app/hubs/project-status',
        ),
        isTrue,
      );
      expect(
        SignalRClient.shouldSendNgrokSkipHeader(
          'https://demo.ngrok.io/hubs/notifications',
        ),
        isTrue,
      );
      expect(
        SignalRClient.shouldSendNgrokSkipHeader(
          'https://DEMO.NGROK.APP/hubs/notifications',
        ),
        isTrue,
      );
    });

    test('returns false for non-ngrok, relative, and malformed URLs', () {
      expect(
        SignalRClient.shouldSendNgrokSkipHeader(
          'https://app.syntrace.io/hubs/notifications',
        ),
        isFalse,
      );
      expect(
        SignalRClient.shouldSendNgrokSkipHeader(
          'http://localhost:8080/hubs/notifications',
        ),
        isFalse,
      );
      expect(
        SignalRClient.shouldSendNgrokSkipHeader(
          'https://ngrok-free.dev.evil.example/hubs/notifications',
        ),
        isFalse,
      );
      expect(
        SignalRClient.shouldSendNgrokSkipHeader('/hubs/notifications'),
        isFalse,
      );
      expect(SignalRClient.shouldSendNgrokSkipHeader(''), isFalse);
    });
  });

  group('SignalRConfig', () {
    test('exposes centralized notifications hub path', () {
      expect(SignalRConfig.notificationsPath, '/hubs/notifications');
      expect(SignalRConfig.notificationsUrl, endsWith('/hubs/notifications'));
    });

    test('notificationRetryDelay backs off exponentially and caps at 5 min', () {
      expect(
        SignalRConfig.notificationRetryDelay(-1),
        const Duration(seconds: 15),
      );
      expect(
        SignalRConfig.notificationRetryDelay(0),
        const Duration(seconds: 15),
      );
      expect(
        SignalRConfig.notificationRetryDelay(1),
        const Duration(seconds: 30),
      );
      expect(
        SignalRConfig.notificationRetryDelay(2),
        const Duration(minutes: 1),
      );
      expect(
        SignalRConfig.notificationRetryDelay(3),
        const Duration(minutes: 2),
      );
      expect(
        SignalRConfig.notificationRetryDelay(4),
        const Duration(minutes: 4),
      );
      expect(
        SignalRConfig.notificationRetryDelay(5),
        const Duration(minutes: 5),
      );
      expect(
        SignalRConfig.notificationRetryDelay(99),
        const Duration(minutes: 5),
      );
    });
  });
}
