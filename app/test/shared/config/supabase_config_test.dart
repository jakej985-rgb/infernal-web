import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/shared/config/supabase_config.dart';

String _jwtWithRole(String role) {
  final header = base64Url.encode(utf8.encode('{"alg":"HS256","typ":"JWT"}'));
  final payload = base64Url.encode(utf8.encode('{"role":"$role"}'));
  return '$header.$payload.signature';
}

void main() {
  group('SupabaseConfig.validate', () {
    test('accepts an https URL and a key', () {
      expect(
        SupabaseConfig.validate(
          url: 'https://example.supabase.co',
          key: 'publishable-key',
        ),
        isNull,
      );
    });

    test('accepts values with surrounding whitespace', () {
      expect(
        SupabaseConfig.validate(
          url: ' https://example.supabase.co ',
          key: ' publishable-key ',
        ),
        isNull,
      );
    });

    test('accepts a legacy anon JWT', () {
      expect(
        SupabaseConfig.validate(
          url: 'https://example.supabase.co',
          key: _jwtWithRole('anon'),
        ),
        isNull,
      );
    });

    test('accepts local http URLs', () {
      expect(
        SupabaseConfig.validate(
          url: 'http://127.0.0.1:54321',
          key: 'local-key',
        ),
        isNull,
      );
      expect(
        SupabaseConfig.validate(
          url: 'http://localhost:54321',
          key: 'local-key',
        ),
        isNull,
      );
    });

    test('rejects a missing URL', () {
      expect(
        SupabaseConfig.validate(url: '  ', key: 'publishable-key'),
        'SUPABASE_URL is missing.',
      );
    });

    test('rejects a remote URL without https', () {
      expect(
        SupabaseConfig.validate(
          url: 'http://example.supabase.co',
          key: 'publishable-key',
        ),
        'SUPABASE_URL must be an https URL.',
      );
      expect(
        SupabaseConfig.validate(
          url: 'http://localhost.example.com',
          key: 'publishable-key',
        ),
        'SUPABASE_URL must be an https URL.',
      );
      expect(
        SupabaseConfig.validate(url: 'example.supabase.co', key: 'key'),
        'SUPABASE_URL must be an https URL.',
      );
      expect(
        SupabaseConfig.validate(url: 'https://', key: 'key'),
        'SUPABASE_URL must be an https URL.',
      );
    });

    test('rejects a missing key', () {
      expect(
        SupabaseConfig.validate(
          url: 'https://example.supabase.co',
          key: ' ',
        ),
        'Set SUPABASE_PUBLISHABLE_KEY or SUPABASE_ANON_KEY.',
      );
    });

    test('rejects secret keys', () {
      const secretMessage =
          'Use the publishable or anon key, not a secret or service role key.';
      expect(
        SupabaseConfig.validate(
          url: 'https://example.supabase.co',
          key: 'sb_secret_example',
        ),
        secretMessage,
      );
      expect(
        SupabaseConfig.validate(
          url: 'https://example.supabase.co',
          key: _jwtWithRole('service_role'),
        ),
        secretMessage,
      );
      expect(
        SupabaseConfig.validate(
          url: 'https://example.supabase.co',
          key: _jwtWithRole('supabase_admin'),
        ),
        secretMessage,
      );
    });
  });
}
