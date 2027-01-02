import 'dart:async';

/// Converts raw Dart/Supabase/network exceptions into concise,
/// human-friendly messages suitable for snackbars and error states.
String friendlyErrorMessage(
  Object error, {
  String fallback = 'Something went wrong. Please try again.',
  int maxLength = 180,
}) {
  if (error is TimeoutException) {
    return 'The request timed out. Please check your connection and try again.';
  }

  final raw = error
      .toString()
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .trim();
  if (raw.isEmpty) return fallback;

  final lower = raw.toLowerCase();
  if (lower.contains('socketexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('connection refused') ||
      lower.contains('network is unreachable') ||
      lower.contains('xmlhttprequest') ||
      lower.contains('failed to fetch')) {
    return 'Could not reach the server. Check your internet connection and try again.';
  }
  if (lower.contains('timeout') || lower.contains('timed out')) {
    return 'The request timed out. Please check your connection and try again.';
  }
  if (lower.contains('invalid login credentials')) {
    return 'Incorrect email or password. Please try again.';
  }
  if (lower.contains('email not confirmed')) {
    return 'Please confirm your email address before signing in.';
  }
  if (lower.contains('jwt expired') || lower.contains('session expired')) {
    return 'Your session expired. Please sign in again.';
  }
  if (lower.contains('permission denied') ||
      lower.contains('row-level security') ||
      lower.contains('forbidden') ||
      lower.contains('42501')) {
    return 'You do not have permission to perform this action.';
  }
  if (lower.contains('duplicate key') || lower.contains('23505')) {
    return 'A matching record already exists.';
  }
  if (lower.contains('foreign key') || lower.contains('23503')) {
    return 'This item is still linked to another record and cannot be changed.';
  }
  if (lower.contains('check constraint') || lower.contains('23514')) {
    return 'One of the values entered is invalid. Please double-check your inputs.';
  }
  if (lower.contains('rate limit') || lower.contains('too many requests')) {
    return 'Too many attempts. Please wait a moment and try again.';
  }

  // Strip common exception class prefixes and PostgREST metadata dumps.
  var cleaned = raw
      .replaceFirst(
        RegExp(
          r'^(Exception|FormatException|StateError|ArgumentError|'
          r'PostgrestException|AuthException|FunctionException|'
          r'StorageException|ClientException)\s*:\s*',
        ),
        '',
      )
      .trim();

  if (cleaned.startsWith('(') && cleaned.contains('message:')) {
    final match = RegExp(r'message:\s*([^,\)]+)').firstMatch(cleaned);
    if (match != null && match.group(1) != null) {
      cleaned = match.group(1)!.trim();
    }
  }
  if (cleaned.isEmpty ||
      cleaned.startsWith('Instance of ') ||
      cleaned.contains('#0 ') ||
      cleaned.contains('package:')) {
    return fallback;
  }
  if (cleaned.length > maxLength) {
    return '${cleaned.substring(0, maxLength - 1).trimRight()}…';
  }
  return cleaned;
}
