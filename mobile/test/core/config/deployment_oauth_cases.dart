// Shared by flutter test and the Dart smoke runner after package resolution.
import 'package:syntrace/core/config/deployment_config.dart';
import 'package:syntrace/core/config/oauth_config.dart';

typedef Case = (String, void Function());

List<Case> deploymentOAuthCases() {
  final web = Uri.parse('https://app.example.com/projects/42');
  final localWeb = Uri.parse('http://localhost:8080/projects');
  const host = 'app.example.com';

  String resolve(
    String value, {
    bool webClient = true,
    DeploymentEnvironment environment = DeploymentEnvironment.production,
    Uri? browser,
  }) => DeploymentConfig.resolveApiBaseUrl(
    value,
    isWeb: webClient,
    browserUri: browser ?? web,
    environment: environment,
  );

  OAuthCallbackPayload? callback(
    String value, {
    OAuthProvider provider = OAuthProvider.jira,
    bool webClient = true,
    String appHost = host,
  }) => OAuthCallbackPayload.parse(
    Uri.parse(value),
    provider: provider,
    isWeb: webClient,
    appLinkHost: appHost,
    browserUri: web,
  );

  return [
    (
      'same-origin API independent of SPA route',
      () => check(resolve('/api') == 'https://app.example.com/api'),
    ),
    (
      'gateway prefix and trailing slash',
      () {
        final url = resolve('/gateway/api/');
        check(url == 'https://app.example.com/gateway/api');
        check(
          DeploymentConfig.signalRBaseFor(url) ==
              'https://app.example.com/gateway',
        );
      },
    ),
    (
      'explicit HTTPS native API',
      () => check(
        resolve('https://api.example.com/api', webClient: false) ==
            'https://api.example.com/api',
      ),
    ),
    for (final value in [
      '',
      '/api',
      '//api.example.com/api',
      'ftp://api.example.com/api',
      'https://user:secret@api.example.com/api',
      'https://api.example.com/api?token=x',
      'https://api.example.com/api#x',
      'https://api.example.com/not-api',
      'https://api.example.com/foo%2Fbar/api',
      'https://api.example.com\\fake/api',
    ])
      (
        'reject native malformed API: ${value.isEmpty ? "(empty)" : value}',
        () => expectThrows<FormatException>(
          () => resolve(value, webClient: false),
        ),
      ),
    for (final env in [
      DeploymentEnvironment.production,
      DeploymentEnvironment.staging,
    ])
      (
        'reject local HTTP in ${env.name}',
        () => expectThrows<FormatException>(
          () => resolve('/api', environment: env, browser: localWeb),
        ),
      ),
    (
      'development web loopback',
      () => check(
        resolve(
              '/api',
              environment: DeploymentEnvironment.development,
              browser: localWeb,
            ) ==
            'http://localhost:8080/api',
      ),
    ),
    for (final local in ['localhost', '127.0.0.1', '10.0.2.2', '10.0.3.2'])
      (
        'development native HTTP $local',
        () => check(
          resolve(
                'http://$local:8081/api',
                webClient: false,
                environment: DeploymentEnvironment.development,
              ) ==
              'http://$local:8081/api',
        ),
      ),
    (
      'development refuses cleartext remote host',
      () => expectThrows<FormatException>(
        () => resolve(
          'http://api.example.com/api',
          environment: DeploymentEnvironment.development,
        ),
      ),
    ),
    (
      'unknown environment rejected',
      () => expectThrows<FormatException>(
        () => DeploymentEnvironment.parse('prod'),
      ),
    ),
    (
      'ngrok header on valid host only',
      () {
        check(DeploymentConfig.isNgrokHost('Demo.Ngrok-Free.Dev'));
        check(!DeploymentConfig.isNgrokHost('ngrok-free.dev.attacker.example'));
        check(!DeploymentConfig.isNgrokHost('app.example.com'));
      },
    ),
    (
      'web remains available without native host',
      () => check(
        OAuthConfig.requestPlatform(
              isWeb: true,
              isMobile: false,
              appLinkHost: '',
            ) ==
            'flutter-web',
      ),
    ),
    (
      'native requests native callback',
      () => check(
        OAuthConfig.requestPlatform(
              isWeb: false,
              isMobile: true,
              appLinkHost: host,
            ) ==
            'flutter-mobile',
      ),
    ),
    for (final badHost in [
      '',
      'http://app.example.com',
      'app.example.com:443',
      '*.example.com',
      'app.example.com/path',
      '127.0.0.1',
      'localhost',
      'oauth-unconfigured.invalid',
    ])
      (
        'native OAuth refuses invalid host: $badHost',
        () => expectThrows<OAuthConfigurationException>(
          () => OAuthConfig.requestPlatform(
            isWeb: false,
            isMobile: true,
            appLinkHost: badHost,
          ),
        ),
      ),
    (
      'native desktop cannot request mobile OAuth',
      () => expectThrows<OAuthConfigurationException>(
        () => OAuthConfig.requestPlatform(
          isWeb: false,
          isMobile: false,
          appLinkHost: host,
        ),
      ),
    ),
    (
      'valid hosted Jira authorization URL',
      () => check(
        OAuthProvider.jira.allowsAuthorizationUri(
          Uri.parse('https://auth.atlassian.com/authorize?state=abc'),
        ),
      ),
    ),
    (
      'valid GitHub user and app authorization URLs',
      () {
        check(
          OAuthProvider.github.allowsAuthorizationUri(
            Uri.parse('https://github.com/login/oauth/authorize?state=abc'),
          ),
        );
        check(
          OAuthProvider.github.allowsAuthorizationUri(
            Uri.parse(
              'https://github.com/apps/syntrace/installations/new?state=abc',
            ),
          ),
        );
      },
    ),
    for (final url in [
      'http://github.com/login/oauth/authorize',
      'https://github.com.evil.example/login/oauth/authorize',
      'https://user@github.com/login/oauth/authorize',
      'https://github.com:8443/login/oauth/authorize',
      'https://github.com/some/repo',
      'https://github.com/login/oauth/authorize#x',
      'https://auth.atlassian.com/authorize',
    ])
      (
        'reject untrusted GitHub authorization URL: $url',
        () =>
            check(!OAuthProvider.github.allowsAuthorizationUri(Uri.parse(url))),
      ),
    (
      'valid native Jira callback',
      () => check(
        callback(
              'https://$host/jira/callback?status=select-site&pendingId=abc',
              webClient: false,
            )?.selectionId ==
            'abc',
      ),
    ),
    (
      'valid relative OS-normalized native callback',
      () => check(
        callback('/jira/callback?status=success', webClient: false)?.status ==
            'success',
      ),
    ),
    (
      'valid web same-origin callback',
      () => check(
        callback(
              'https://$host/jira/callback?status=cancelled&reason=access_denied',
            )?.status ==
            'cancelled',
      ),
    ),
    (
      'GitHub confirm and terminal statuses',
      () {
        check(
          callback(
                '/github/callback?status=confirm&completionId=abc',
                provider: OAuthProvider.github,
              )?.selectionId ==
              'abc',
        );
        for (final status in [
          'failed',
          'cancelled',
          'success',
          'awaiting-approval',
          'no-eligible-installations',
        ]) {
          check(
            callback(
                  '/github/callback?status=$status',
                  provider: OAuthProvider.github,
                )?.status ==
                status,
          );
        }
      },
    ),
    for (final uri in [
      '/jira/callback',
      '/jira/callback?status=select-site',
      '/jira/callback?status=select-site&pendingId=',
      '/jira/callback?status=select-site&pendingId=%20',
      '/jira/callback?status=success&status=failed',
      '/jira/callback?status=success&pendingId=abc',
      '/jira/callback?status=success&access_token=abc',
      '/jira/callback?status=success#secret',
      '/jira/callback?status=confirm&completionId=abc',
      '/github/callback?status=success',
      'https://evil.example/jira/callback?status=success',
    ])
      (
        'reject invalid Jira callback: $uri',
        () => check(callback(uri) == null),
      ),
    (
      'wrong native link origin denied',
      () {
        check(
          callback(
                'https://evil.example/jira/callback?status=success',
                webClient: false,
              ) ==
              null,
        );
        check(
          callback(
                'http://$host/jira/callback?status=success',
                webClient: false,
              ) ==
              null,
        );
        check(
          callback(
                'https://$host:8443/jira/callback?status=success',
                webClient: false,
              ) ==
              null,
        );
      },
    ),
    (
      'unconfigured native callback denied',
      () => check(
        callback(
              '/jira/callback?status=success',
              webClient: false,
              appHost: '',
            ) ==
            null,
      ),
    ),
  ];
}

void check(bool condition) {
  if (!condition) throw StateError('Contract assertion failed');
}

void expectThrows<T extends Object>(void Function() fn) {
  try {
    fn();
  } catch (error) {
    if (error is T) return;
    rethrow;
  }
  throw StateError('Expected $T');
}
