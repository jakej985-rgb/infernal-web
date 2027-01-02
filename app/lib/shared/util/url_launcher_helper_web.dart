// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

void openUrl(String url) {
  html.window.location.href = url;
}

void openExternalUrl(String url) {
  html.window.open(url, '_blank', 'noopener,noreferrer');
}

String getCurrentUrl() {
  // Strip code/state query params if present to prevent redirect loops
  final uri = Uri.parse(html.window.location.href);
  final cleanedUri = uri.replace(queryParameters: {});
  return cleanedUri.toString();
}
