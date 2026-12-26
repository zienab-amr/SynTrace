/// The public React origin must be supplied by deployment configuration.
class MeetingGuestLink {
  static Uri? parseOrigin(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    return uri;
  }

  static String build(Uri origin, String token) {
    if (parseOrigin(origin.toString()) == null ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(token)) {
      throw const FormatException('Invalid guest invitation configuration.');
    }
    return origin
        .replace(path: '/web/meeting/join', fragment: 'token=$token')
        .toString();
  }
}
