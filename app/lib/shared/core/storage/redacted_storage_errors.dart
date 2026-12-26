/// Strips presigned query parameters, AWS SigV4 signatures, bearer tokens,
/// JWTs, and storage endpoint URLs from error strings and telemetry payloads
/// (V-08). Mirrors `supabase/functions/shared/storage/security_utils.ts`.
String redactSensitiveUrls(String input) {
  if (input.isEmpty) return '';
  var out = input;
  out = out.replaceAllMapped(
    RegExp(r'\b(Bearer|Basic)\s+[A-Za-z0-9\-._~+/=]+', caseSensitive: false),
    (m) => '${m[1]} [REDACTED]',
  );
  out = out.replaceAll(
    RegExp(r'\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b'),
    '[REDACTED_JWT]',
  );
  out = out.replaceAll(
    RegExp(
      r'''https?://[^\s"'<>)]*(?:r2\.cloudflarestorage\.com|amazonaws\.com|X-Amz-|response-content-|storage/v1/object)[^\s"'<>)]*''',
      caseSensitive: false,
    ),
    '[REDACTED_STORAGE_URL]',
  );
  out = out.replaceAllMapped(
    RegExp(r'''(https?://[^\s"'<>?)]+)\?[^\s"'<>)]*''', caseSensitive: false),
    (m) => '${m[1]}?[REDACTED]',
  );
  out = out.replaceAllMapped(
    RegExp(
      r'''\b(X-Amz-(?:Signature|Credential|Security-Token|Date)|access_token|refresh_token|token|apikey|api_key|sig|signature)=[^&\s"'<>]+''',
      caseSensitive: false,
    ),
    (m) => '${m[1]}=[REDACTED]',
  );
  return out;
}

/// Safe exception thrown by private-document and ID-scan services.
/// Messages are always passed through [redactSensitiveUrls].
class PrivateStorageException implements Exception {
  PrivateStorageException({
    required this.code,
    required String message,
    this.statusCode,
  }) : message = redactSensitiveUrls(message);

  final String code;
  final String message;
  final int? statusCode;

  bool get isExpiredUrl =>
      statusCode == 401 ||
      statusCode == 403 ||
      code == 'url_expired' ||
      code == 'upload_expired' ||
      code == 'capability_token_expired';

  @override
  String toString() => message;
}
