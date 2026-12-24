// Shared password rule for new accounts and password changes.
// Keep these rules in sync with PasswordPolicy in the Flutter app.

export const PASSWORD_RULES: Array<{ test: (value: string) => boolean; error: string }> = [
  {
    test: (value) => value.length >= 8,
    error: "Password must be at least 8 characters.",
  },
  {
    test: (value) => /[A-Z]/.test(value),
    error: "Password must include an uppercase letter.",
  },
  {
    test: (value) => /[a-z]/.test(value),
    error: "Password must include a lowercase letter.",
  },
  {
    test: (value) => /[^A-Za-z0-9\s]/.test(value),
    error: "Password must include a special character.",
  },
];

/// Returns the first rule the password fails, or null when it is valid.
export function failedPasswordRule(password: string): string | null {
  return PASSWORD_RULES.find((rule) => !rule.test(password))?.error ?? null;
}
