import 'package:syntrace/core/network/api_endpoints.dart';

class SignalRConfig {
  SignalRConfig._();

  static const String projectStatusPath = '/hubs/project-status';
  static const String notificationsPath = '/hubs/notifications';

  static String get projectStatusUrl => ApiEndpoints.projectStatusHub;
  static String get notificationsUrl =>
      '${ApiEndpoints.signalRBaseUrl}$notificationsPath';

  static const List<int> reconnectDelays = [0, 2000, 5000, 10000, 30000];

  static const List<Duration> notificationRetryBackoff = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 4),
    Duration(minutes: 5),
  ];

  static Duration notificationRetryDelay(int attempt) {
    if (attempt <= 0) return notificationRetryBackoff.first;
    final index = attempt >= notificationRetryBackoff.length
        ? notificationRetryBackoff.length - 1
        : attempt;
    return notificationRetryBackoff[index];
  }
}
