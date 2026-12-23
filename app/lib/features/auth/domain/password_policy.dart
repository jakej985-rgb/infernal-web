/// Password rules for new accounts.
///
/// A password needs at least 8 characters, one uppercase letter, one lowercase
/// letter and one special character.
abstract final class PasswordPolicy {
  static const int minLength = 8;

  static final RegExp _uppercase = RegExp(r'[A-Z]');
  static final RegExp _lowercase = RegExp(r'[a-z]');
  static final RegExp _special = RegExp(r'[^A-Za-z0-9\s]');
  static final RegExp _digit = RegExp(r'[0-9]');

  static bool hasMinLength(String value) => value.length >= minLength;
  static bool hasUppercase(String value) => _uppercase.hasMatch(value);
  static bool hasLowercase(String value) => _lowercase.hasMatch(value);
  static bool hasSpecial(String value) => _special.hasMatch(value);
  static bool hasDigit(String value) => _digit.hasMatch(value);

  /// Returns the first rule the password fails, or null when it is valid.
  static String? validate(String? value) {
    if (value == null || value.isEmpty) {
      return 'Password required';
    }
    if (!hasMinLength(value)) {
      return 'Password must be at least 8 characters';
    }
    if (!hasUppercase(value)) {
      return 'Password must include an uppercase letter';
    }
    if (!hasLowercase(value)) {
      return 'Password must include a lowercase letter';
    }
    if (!hasSpecial(value)) {
      return 'Password must include a special character';
    }
    return null;
  }

  /// Rates the password from weak to strong.
  ///
  /// A password is only GOOD or STRONG after it meets all four rules. Longer
  /// passwords (12+ characters) or ones with a digit reach STRONG.
  static PasswordStrength strengthOf(String value) {
    if (value.isEmpty) return PasswordStrength.empty;
    final rulesMet = [
      hasMinLength(value),
      hasUppercase(value),
      hasLowercase(value),
      hasSpecial(value),
    ].where((met) => met).length;
    if (rulesMet <= 1) return PasswordStrength.weak;
    if (rulesMet < 4) return PasswordStrength.fair;
    if (value.length >= 12 || hasDigit(value)) {
      return PasswordStrength.strong;
    }
    return PasswordStrength.good;
  }
}

enum PasswordStrength {
  empty('', 0),
  weak('WEAK', 1),
  fair('FAIR', 2),
  good('GOOD', 3),
  strong('STRONG', 4);

  const PasswordStrength(this.label, this.filledSegments);

  final String label;
  final int filledSegments;
}
