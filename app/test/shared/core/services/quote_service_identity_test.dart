import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:infernal_ink_steel/shared/cache/id_mapper.dart';
import 'package:infernal_ink_steel/shared/core/services/quote_service.dart';
import 'package:infernal_ink_steel/shared/data/org_provider.dart';
import 'package:infernal_ink_steel/shared/domain/quote.dart';
import 'package:infernal_ink_steel/shared/util/shared_prefs_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Quote _sampleQuote({int artistId = 0, int? clientId}) => Quote(
  id: 0,
  artistId: artistId,
  clientId: clientId,
  placement: 'Forearm',
  style: 'Blackwork',
  createdAt: DateTime(2026, 12, 26),
);

void main() {
  const validArtistUuid = '6d257573-c649-466b-9596-64eaf5be09bb';
  const validClientUuid = '8555faba-d0cc-4714-9e8f-360dfa2491d0';

  Future<({ProviderContainer container, IdMapper mapper, QuoteService service})>
  createHarness({
    String orgId = 'staging-shop-a',
    String? Function()? authUserIdProvider,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final mapper = IdMapper(prefs);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        idMapperProvider.overrideWithValue(mapper),
        orgIdProvider.overrideWith((ref) => orgId),
        quoteServiceProvider.overrideWith(
          (ref) => QuoteService(ref, authUserIdProvider: authUserIdProvider),
        ),
      ],
    );
    addTearDown(container.dispose);
    return (
      container: container,
      mapper: mapper,
      service: container.read(quoteServiceProvider),
    );
  }

  test('fails closed when org_id is empty or tester placeholder', () async {
    for (final orgId in ['', '   ', 'tester']) {
      final h = await createHarness(
        orgId: orgId,
        authUserIdProvider: () => validArtistUuid,
      );
      expect(
        () => h.service.resolveCreateIdentity(_sampleQuote()),
        throwsA(isA<StateError>()),
        reason: 'org_id="$orgId" must be rejected',
      );
    }
  });

  test('fails closed when artistId > 0 has no IdMapper entry', () async {
    final h = await createHarness(authUserIdProvider: () => validArtistUuid);
    expect(
      () => h.service.resolveCreateIdentity(_sampleQuote(artistId: 42)),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'fails closed when artistId == 0 and no auth user UUID exists',
    () async {
      final h = await createHarness(authUserIdProvider: () => null);
      expect(
        () => h.service.resolveCreateIdentity(_sampleQuote(artistId: 0)),
        throwsA(isA<StateError>()),
      );
    },
  );

  test('rejects default-artist-uuid and non-UUID artist overrides', () async {
    final h = await createHarness(authUserIdProvider: () => validArtistUuid);
    expect(
      () => h.service.resolveCreateIdentity(
        _sampleQuote(),
        artistUuid: 'default-artist-uuid',
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      () => h.service.resolveCreateIdentity(
        _sampleQuote(),
        artistUuid: 'not-a-uuid',
      ),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'resolveClientUuid preserves null and fails closed when unmapped',
    () async {
      final h = await createHarness(authUserIdProvider: () => validArtistUuid);
      expect(h.service.resolveClientUuid(null), isNull);
      expect(() => h.service.resolveClientUuid(99), throwsA(isA<StateError>()));
      final mappedClientId = await h.mapper.registerUuid(
        'client',
        validClientUuid,
      );
      expect(h.service.resolveClientUuid(mappedClientId), validClientUuid);
    },
  );

  test('fails closed when clientId has no valid UUID mapping', () async {
    final h = await createHarness(authUserIdProvider: () => validArtistUuid);
    expect(
      () => h.service.resolveCreateIdentity(_sampleQuote(clientId: 99)),
      throwsA(isA<StateError>()),
    );

    final badClientId = await h.mapper.registerUuid('client', 'legacy-text-id');
    expect(
      () =>
          h.service.resolveCreateIdentity(_sampleQuote(clientId: badClientId)),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'resolves canonical UUIDs from auth user, IdMapper, and explicit override',
    () async {
      final h = await createHarness(authUserIdProvider: () => validArtistUuid);
      final mappedClientId = await h.mapper.registerUuid(
        'client',
        validClientUuid,
      );
      final mappedArtistId = await h.mapper.registerUuid(
        'user',
        validArtistUuid,
      );

      final fromAuth = h.service.resolveCreateIdentity(
        _sampleQuote(artistId: 0, clientId: mappedClientId),
      );
      expect(fromAuth.orgId, 'staging-shop-a');
      expect(fromAuth.clientUuid, validClientUuid);
      expect(fromAuth.artistUuid, validArtistUuid);

      final fromMapper = h.service.resolveCreateIdentity(
        _sampleQuote(artistId: mappedArtistId),
      );
      expect(fromMapper.clientUuid, isNull);
      expect(fromMapper.artistUuid, validArtistUuid);

      const overrideUuid = '7a7a09d7-6996-4201-bb26-1aba7c24269f';
      final fromOverride = h.service.resolveCreateIdentity(
        _sampleQuote(artistId: 0),
        artistUuid: overrideUuid,
      );
      expect(fromOverride.artistUuid, overrideUuid);
    },
  );
}
