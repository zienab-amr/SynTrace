import 'package:flutter/foundation.dart';
import 'package:syntrace/core/config/oauth_config.dart';

String get integrationOAuthPlatform => OAuthConfig.requestPlatform(
  isWeb: kIsWeb,
  isMobile:
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS,
  appLinkHost: OAuthConfig.appLinkHost,
);
