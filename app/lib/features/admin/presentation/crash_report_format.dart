// Short labels for values shown on the Crash Reports page.

String shortCrashMessage(String message) {
  final trimmed = message.trim();
  if (trimmed.isEmpty) return 'this report';
  return trimmed.length <= 60 ? trimmed : '${trimmed.substring(0, 60)}...';
}

String crashVersionLabel(String version) {
  final trimmed = version.trim();
  return trimmed.isEmpty ? 'unknown' : 'v$trimmed';
}

String crashPlatformLabel(String platform) {
  final trimmed = platform.trim();
  return trimmed.isEmpty ? 'unknown' : trimmed;
}
