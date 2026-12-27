import 'dart:async';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../../features/auth/domain/auth_service.dart';
import '../../features/auth/domain/auth_state.dart';

part 'org_provider.g.dart';

/// True when [orgId] is empty or still set to the unauthenticated `'tester'`
/// placeholder returned by [orgIdProvider] before a session resolves.
bool isUnresolvedOrgId(String orgId) {
  final trimmed = orgId.trim();
  return trimmed.isEmpty || trimmed == 'tester';
}

/// Returns a stream that stays pending without querying PostgREST or opening
/// a Realtime channel until the caller cancels.
Stream<T> pendingOrgStream<T>() {
  late final StreamController<T> pending;
  pending = StreamController<T>(
    onCancel: () {
      if (!pending.isClosed) {
        return pending.close();
      }
      return null;
    },
  );
  return pending.stream;
}

@riverpod
String orgId(Ref ref) {
  final authState = ref.watch(authServiceProvider);
  return authState.value?.maybeMap(
    authenticated: (s) => s.user.orgId,
    orElse: () => 'tester',
  ) ?? 'tester';
}
