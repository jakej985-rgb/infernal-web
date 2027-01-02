import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/shared/util/error_message_helper.dart';

void main() {
  test('maps common network and auth exceptions to friendly copy', () {
    expect(
      friendlyErrorMessage(TimeoutException('slow')),
      'The request timed out. Please check your connection and try again.',
    );
    expect(
      friendlyErrorMessage(Exception('SocketException: Failed host lookup')),
      'Could not reach the server. Check your internet connection and try again.',
    );
    expect(
      friendlyErrorMessage('AuthException: Invalid login credentials'),
      'Incorrect email or password. Please try again.',
    );
    expect(
      friendlyErrorMessage('PostgrestException: permission denied for table'),
      'You do not have permission to perform this action.',
    );
    expect(
      friendlyErrorMessage('Exception: 23505 duplicate key value violates'),
      'A matching record already exists.',
    );
  });

  test('strips prefixes, avoids stack dumps, and caps length', () {
    expect(
      friendlyErrorMessage(Exception('Please enter a shop name.')),
      'Please enter a shop name.',
    );
    expect(
      friendlyErrorMessage('PostgrestException: (message: Bad value, code: 400)'),
      'Bad value',
    );
    expect(
      friendlyErrorMessage('#0 package:app/main.dart:10:5'),
      'Something went wrong. Please try again.',
    );
    final longMsg = 'A' * 300;
    final shortened = friendlyErrorMessage(longMsg, maxLength: 50);
    expect(shortened.length, lessThanOrEqualTo(50));
    expect(shortened.endsWith('…'), isTrue);
  });
}
