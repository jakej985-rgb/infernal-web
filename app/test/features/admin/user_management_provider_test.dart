import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/features/admin/data/user_management_provider.dart';
import 'package:infernal_ink_steel/shared/core/services/user_service.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';
import 'package:infernal_ink_steel/shared/domain/user.dart';

class _FakeUserService extends UserService {
  // ignore: use_super_parameters
  _FakeUserService(Ref ref, this.updatedUsers, [this.createdUsers])
    : super(ref);

  final List<User> updatedUsers;
  final List<({String uid, String? orgId, String email})>? createdUsers;

  @override
  Future<void> updateUser(User user) async {
    updatedUsers.add(user);
  }

  @override
  Future<void> createUserWithUid({
    required String uid,
    required String email,
    required String displayName,
    required String role,
    required double hourlyRate,
    String? orgId,
    String? username,
  }) async {
    createdUsers?.add((uid: uid, orgId: orgId, email: email));
  }
}

class _OrgHolder {
  _OrgHolder(this.value);
  String value;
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

ProviderContainer _makeCreateContainer({
  required String Function() readOrgId,
  required List<({String uid, String? orgId, String email})> created,
  required AuthSignUpUser signUpUser,
}) {
  return ProviderContainer(
    overrides: [
      orgIdProvider.overrideWith((ref) => readOrgId()),
      userServiceProvider.overrideWith(
        (ref) => _FakeUserService(ref, [], created),
      ),
      userManagementServiceProvider.overrideWith(
        (ref) => UserManagementService(ref, signUpUser: signUpUser),
      ),
    ],
  );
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

  test('createUser captures active org before async signUp and passes it explicitly', () async {
    final holder = _OrgHolder('staging-shop-a');
    final created = <({String uid, String? orgId, String email})>[];
    final container = _makeCreateContainer(
      readOrgId: () => holder.value,
      created: created,
      signUpUser: (email, password) async => 'new-uid-123',
    );
    addTearDown(container.dispose);

    await container
        .read(userManagementServiceProvider)
        .createUser(
          email: 'new@shop-a.test',
          username: 'newartist',
          password: 'Valid!Password1',
          displayName: 'New Artist',
          role: 'artist',
        );

    expect(created, [
      (uid: 'new-uid-123', orgId: 'staging-shop-a', email: 'new@shop-a.test'),
    ]);
  });

  test('createUser rejects fallback tester or empty org before signUp', () async {
    for (final invalidOrg in ['tester', '']) {
      var signUpCalled = false;
      final created = <({String uid, String? orgId, String email})>[];
      final container = _makeCreateContainer(
        readOrgId: () => invalidOrg,
        created: created,
        signUpUser: (email, password) async {
          signUpCalled = true;
          return 'should-not-happen';
        },
      );
      addTearDown(container.dispose);

      await expectLater(
        container
            .read(userManagementServiceProvider)
            .createUser(
              email: 'blocked@shop.test',
              username: 'blocked',
              password: 'Valid!Password1',
              displayName: 'Blocked',
              role: 'artist',
            ),
        throwsA(isA<Exception>()),
      );
      expect(signUpCalled, isFalse);
      expect(created, isEmpty);
    }
  });

  test('createUser aborts without inserting if orgId changes during async signUp', () async {
    final holder = _OrgHolder('staging-shop-a');
    final created = <({String uid, String? orgId, String email})>[];
    final signUpCompleter = Completer<String>();
    final container = _makeCreateContainer(
      readOrgId: () => holder.value,
      created: created,
      signUpUser: (email, password) => signUpCompleter.future,
    );
    addTearDown(container.dispose);

    final pending = container
        .read(userManagementServiceProvider)
        .createUser(
          email: 'race@shop-a.test',
          username: 'race',
          password: 'Valid!Password1',
          displayName: 'Race User',
          role: 'artist',
        );

    holder.value = 'staging-shop-b';
    container.invalidate(orgIdProvider);
    signUpCompleter.complete('uid-after-switch');

    await expectLater(pending, throwsA(isA<Exception>()));
    expect(created, isEmpty);
  });
}
