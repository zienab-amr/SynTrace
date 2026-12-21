enum OAuthProvider {
  jira('/jira/callback', 'pendingId'),
  github('/github/callback', 'completionId');

  const OAuthProvider(this.callbackPath, this.selectionParameter);
  final String callbackPath;
  final String selectionParameter;

  bool allowsStatus(String value) {
    const common = {'success', 'cancelled', 'failed'};
    return common.contains(value) ||
        (this == jira
            ? value == 'select-site'
            : const {
                'confirm',
                'awaiting-approval',
                'no-eligible-installations',
              }.contains(value));
  }

  bool requiresSelection(String status) =>
      this == jira ? status == 'select-site' : status == 'confirm';

  // SynTrace currently supports hosted Atlassian and GitHub only.
  bool allowsAuthorizationUri(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        uri.hasFragment) {
      return false;
    }
    return switch (this) {
      jira => uri.host == 'auth.atlassian.com' && uri.path == '/authorize',
      github =>
        uri.host == 'github.com' &&
            (uri.path == '/login/oauth/authorize' ||
                RegExp(r'^/apps/[^/]+/installations/new$').hasMatch(uri.path)),
    };
  }
}

class OAuthConfigurationException implements Exception {
  const OAuthConfigurationException(this.message);
  final String message;
}

class OAuthConfig {
  OAuthConfig._();

  static const appLinkHost = String.fromEnvironment('OAUTH_APP_LINK_HOST');

  static bool isValidAppLinkHost(String host) {
    // A public DNS hostname, not a URL, IP, wildcard or placeholder.
    if (host.length > 253 || host.endsWith('.invalid')) return false;
    return RegExp(
      r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$',
    ).hasMatch(host);
  }

  static String requestPlatform({
    required bool isWeb,
    required bool isMobile,
    required String appLinkHost,
  }) {
    if (isWeb) return 'flutter-web';
    if (!isMobile) {
      throw const OAuthConfigurationException(
        'Connect Jira or GitHub using SynTrace Web or a configured mobile app.',
      );
    }
    if (!isValidAppLinkHost(appLinkHost)) {
      throw const OAuthConfigurationException(
        'Mobile integration callback is not configured. Contact your administrator or use SynTrace Web.',
      );
    }
    return 'flutter-mobile';
  }
}

class OAuthCallbackPayload {
  const OAuthCallbackPayload._(this.status, this.selectionId);
  final String status;
  final String? selectionId;

  static OAuthCallbackPayload? parse(
    Uri uri, {
    required OAuthProvider provider,
    required bool isWeb,
    required String appLinkHost,
    required Uri browserUri,
  }) {
    if ((!isWeb && !OAuthConfig.isValidAppLinkHost(appLinkHost)) ||
        uri.path != provider.callbackPath ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      return null;
    }

    if (uri.hasAuthority || uri.hasScheme) {
      if (isWeb) {
        if ((uri.scheme != 'https' && uri.scheme != 'http') ||
            !uri.hasAuthority ||
            (browserUri.scheme != 'https' && browserUri.scheme != 'http') ||
            uri.origin != browserUri.origin) {
          return null;
        }
      } else if (uri.scheme != 'https' ||
          uri.port != 443 ||
          !OAuthConfig.isValidAppLinkHost(appLinkHost) ||
          uri.host != appLinkHost) {
        return null;
      }
    }

    final all = uri.queryParametersAll;
    final accepted = {'status', 'reason', provider.selectionParameter};
    if (all.keys.any((key) => !accepted.contains(key)) ||
        all.values.any((values) => values.length != 1)) {
      return null;
    }
    final status = uri.queryParameters['status'];
    if (status == null || !provider.allowsStatus(status)) return null;
    final selectionId = uri.queryParameters[provider.selectionParameter];
    if (provider.requiresSelection(status)) {
      if (selectionId == null ||
          selectionId.isEmpty ||
          selectionId.length > 256 ||
          RegExp(r'\s|[\x00-\x1f\x7f]').hasMatch(selectionId)) {
        return null;
      }
    } else if (selectionId != null) {
      return null;
    }
    return OAuthCallbackPayload._(status, selectionId);
  }
}
