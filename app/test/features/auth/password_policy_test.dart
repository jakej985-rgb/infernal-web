import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/auth/domain/password_policy.dart';

void main() {
  group('PasswordPolicy.validate', () {
    test('accepts a password with every required character type', () {
      expect(PasswordPolicy.validate('Abcdef1!'), isNull);
      expect(PasswordPolicy.validate('Abcdefg!'), isNull);
    });

    test('rejects an empty password', () {
      expect(PasswordPolicy.validate(''), 'Password required');
      expect(PasswordPolicy.validate(null), 'Password required');
    });

    test('rejects a password shorter than 8 characters', () {
      expect(
        PasswordPolicy.validate('Abcde1!'),
        'Password must be at least 8 characters',
      );
    });

    test('rejects a password without an uppercase letter', () {
      expect(
        PasswordPolicy.validate('abcdefg1!'),
        'Password must include an uppercase letter',
      );
    });

    test('rejects a password without a lowercase letter', () {
      expect(
        PasswordPolicy.validate('ABCDEFG1!'),
        'Password must include a lowercase letter',
      );
    });

    test('rejects a password without a special character', () {
      expect(
        PasswordPolicy.validate('Abcdefg1'),
        'Password must include a special character',
      );
    });

    test('does not count a space as a special character', () {
      expect(
        PasswordPolicy.validate('Abcdefg 1'),
        'Password must include a special character',
      );
    });
  });

  group('PasswordPolicy.strengthOf', () {
    test('is empty for an empty password', () {
      expect(PasswordPolicy.strengthOf(''), PasswordStrength.empty);
    });

    test('is weak when one or zero rules are met', () {
      expect(PasswordPolicy.strengthOf('abc'), PasswordStrength.weak);
    });

    test('is fair while a required rule is missing', () {
      expect(PasswordPolicy.strengthOf('abcdefgh'), PasswordStrength.fair);
      expect(PasswordPolicy.strengthOf('Abcdefg1'), PasswordStrength.fair);
    });

    test('is good when all rules are met without length or digit bonus', () {
      expect(PasswordPolicy.strengthOf('Abcdefg!'), PasswordStrength.good);
    });

    test('is strong when all rules are met with a digit or 12+ characters', () {
      expect(PasswordPolicy.strengthOf('Abcdef1!'), PasswordStrength.strong);
      expect(
        PasswordPolicy.strengthOf('Abcdefghijkl!'),
        PasswordStrength.strong,
      );
    });
  });
}
