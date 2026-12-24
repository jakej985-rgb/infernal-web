import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/user_management_provider.dart';
import 'package:infernal_ink_steel/shared/core/services/user_service.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _FakeUserService extends UserService {
  // ignore: use_super_parameters
  _FakeUserService(Ref ref, this.updatedUsers) : super(ref);

  final List<User> updatedUsers;

  @override
  Future<void> updateUser(User user) async {
    updatedUsers.add(user);
  }
}

typedef _ResetCall = ({String email, String? redirectTo});

User _shopUser() => User(
  id: 7,
  username: 'artist',
  email: 'artist@example.com',
  displayName: 'Ink Artist',
  orgId: 'mystic',
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Future<({List<User> updatedUsers, List<_ResetCall> resetCalls})> _runUpdate({
  required bool isWeb,
  required Uri baseUri,
}) async {
  final updatedUsers = <User>[];
  final resetCalls = <_ResetCall>[];
  final container = ProviderContainer(
    overrides: [
      userServiceProvider.overrideWith(
        (ref) => _FakeUserService(ref, updatedUsers),
      ),
      userManagementServiceProvider.overrideWith(
        (ref) => UserManagementService(
          ref,
          resetPasswordEmailSender: (email, {redirectTo}) async {
            resetCalls.add((email: email, redirectTo: redirectTo));
          },
          isWeb: isWeb,
          baseUri: baseUri,
        ),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.listen(userManagementServiceProvider, (_, _) {});
  await container
      .read(userManagementServiceProvider)
      .updateUser(_shopUser(), newPassword: 'NewPassword1!');
  return (updatedUsers: updatedUsers, resetCalls: resetCalls);
}

void main() {
  test('updateUser sends admin reset to the fixed local app port', () async {
    final result = await _runUpdate(
      isWeb: true,
      baseUri: Uri.parse('http://127.0.0.1:3000/admin/users?tab=shops'),
    );

    expect(result.updatedUsers, hasLength(1));
    expect(result.resetCalls, hasLength(1));
    expect(result.resetCalls.single.email, 'artist@example.com');
    expect(
      result.resetCalls.single.redirectTo,
      'http://127.0.0.1:3000/reset-password',
    );
  });

  test('updateUser sends admin reset to the public app origin', () async {
    final result = await _runUpdate(
      isWeb: true,
      baseUri: Uri.parse('https://www.inkandsteel.xyz/admin/users'),
    );

    expect(result.resetCalls, hasLength(1));
    expect(
      result.resetCalls.single.redirectTo,
      'https://www.inkandsteel.xyz/reset-password',
    );
  });

  test('updateUser omits redirectTo outside the web app', () async {
    final result = await _runUpdate(
      isWeb: false,
      baseUri: Uri.parse('https://www.inkandsteel.xyz/admin/users'),
    );

    expect(result.resetCalls, hasLength(1));
    expect(result.resetCalls.single.redirectTo, isNull);
  });
}
