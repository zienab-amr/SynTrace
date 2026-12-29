// Pure Dart: transport and deployment validation shared by every API client.
enum DeploymentEnvironment {
  development,
  staging,
  production;

  static DeploymentEnvironment parse(String value) => switch (value) {
    'development' => development,
    'staging' => staging,
    'production' => production,
    _ => throw const FormatException(
      'APP_ENV must be development, staging, or production.',
    ),
  };
}

class DeploymentConfig {
  DeploymentConfig._();

  static String resolveApiBaseUrl(
    String value, {
    required bool isWeb,
    required Uri browserUri,
    required DeploymentEnvironment environment,
  }) {
    final raw = value.trim();
    final parsed = Uri.tryParse(raw);
    if (parsed == null ||
        raw.isEmpty ||
        raw.contains('\\') ||
        RegExp(r'[\x00-\x20\x7f]').hasMatch(raw)) {
      throw const FormatException(
        'Set API_BASE_URL to an API URL ending in /api.',
      );
    }

    final Uri uri;
    if (parsed.hasScheme) {
      uri = parsed;
    } else if (isWeb && raw.startsWith('/') && !raw.startsWith('//')) {
      uri = browserUri.resolveUri(parsed);
    } else {
      throw const FormatException(
        'Use an absolute API URL on native or a root-relative URL on web.',
      );
    }

    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    if ((uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !path.endsWith('/api') ||
        path.split('/').any((part) => part == '.' || part == '..') ||
        uri.pathSegments.any(
          (part) => part.contains('/') || part.contains('\\'),
        )) {
      throw const FormatException(
        'API_BASE_URL must be a clean HTTP(S) URL ending in /api.',
      );
    }

    if (uri.scheme == 'http' &&
        (environment != DeploymentEnvironment.development ||
            !_isLocalDevelopmentHost(uri.host))) {
      throw const FormatException(
        'HTTPS is required. HTTP is allowed only for local development.',
      );
    }
    return uri.replace(path: path).toString();
  }

  static bool _isLocalDevelopmentHost(String host) => const {
    'localhost',
    '127.0.0.1',
    '::1',
    '10.0.2.2',
    '10.0.3.2',
  }.contains(host.toLowerCase());

  static String signalRBaseFor(String absoluteApiUrl) {
    final uri = Uri.parse(absoluteApiUrl);
    final path = uri.path.replaceFirst(RegExp(r'/api/?$'), '');
    return uri.replace(path: path).toString().replaceFirst(RegExp(r'/$'), '');
  }

  static bool isNgrokHost(String host) {
    final normalized = host.toLowerCase();
    return const [
      'ngrok-free.dev',
      'ngrok-free.app',
      'ngrok.io',
      'ngrok.app',
    ].any((suffix) => normalized == suffix || normalized.endsWith('.$suffix'));
  }
}
