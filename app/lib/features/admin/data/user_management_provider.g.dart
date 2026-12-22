// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'user_management_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(allUsers)
final allUsersProvider = AllUsersProvider._();

final class AllUsersProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<domain.User>>,
          List<domain.User>,
          Stream<List<domain.User>>
        >
    with
        $FutureModifier<List<domain.User>>,
        $StreamProvider<List<domain.User>> {
  AllUsersProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'allUsersProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$allUsersHash();

  @$internal
  @override
  $StreamProviderElement<List<domain.User>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<domain.User>> create(Ref ref) {
    return allUsers(ref);
  }
}

String _$allUsersHash() => r'5639961834be5c8591b12fc9ab9e2d796bdec478';

@ProviderFor(platformAdmins)
final platformAdminsProvider = PlatformAdminsProvider._();

final class PlatformAdminsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<domain.User>>,
          List<domain.User>,
          FutureOr<List<domain.User>>
        >
    with
        $FutureModifier<List<domain.User>>,
        $FutureProvider<List<domain.User>> {
  PlatformAdminsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'platformAdminsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$platformAdminsHash();

  @$internal
  @override
  $FutureProviderElement<List<domain.User>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<domain.User>> create(Ref ref) {
    return platformAdmins(ref);
  }
}

String _$platformAdminsHash() => r'96afc14bfbdd768fb1149ff057e967e1244f2e48';

@ProviderFor(userManagementService)
final userManagementServiceProvider = UserManagementServiceProvider._();

final class UserManagementServiceProvider
    extends
        $FunctionalProvider<
          UserManagementService,
          UserManagementService,
          UserManagementService
        >
    with $Provider<UserManagementService> {
  UserManagementServiceProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'userManagementServiceProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$userManagementServiceHash();

  @$internal
  @override
  $ProviderElement<UserManagementService> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  UserManagementService create(Ref ref) {
    return userManagementService(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UserManagementService value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UserManagementService>(value),
    );
  }
}

String _$userManagementServiceHash() =>
    r'0fbca476f9151b8a02b8019797470f04453c1fdc';
