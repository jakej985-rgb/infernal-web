import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart' as uuid;
import '../../cache/id_mapper.dart';
import '../../data/org_provider.dart';
import '../../domain/quote.dart' as domain;

part 'quote_service.g.dart';

@riverpod
QuoteService quoteService(Ref ref) {
  ref.watch(orgIdProvider);
  return QuoteService(ref);
}

class QuoteService {
  final Ref _ref;
  final String? Function()? _authUserIdProvider;

  static final RegExp _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  QuoteService(this._ref, {String? Function()? authUserIdProvider})
    : _authUserIdProvider = authUserIdProvider;

  IdMapper get _idMapper => _ref.read(idMapperProvider);
  String get _orgId => _ref.read(orgIdProvider);

  String _requireUuid(String? candidate, String label) {
    final trimmed = candidate?.trim() ?? '';
    if (trimmed.isEmpty || !_uuidPattern.hasMatch(trimmed)) {
      throw StateError('Cannot resolve valid UUID for $label.');
    }
    return trimmed;
  }

  /// Resolves an optional client ID to a validated UUID, failing closed if the
  /// ID is present without a valid mapping.
  String? resolveClientUuid(int? clientId) {
    if (clientId == null) return null;
    return _requireUuid(
      _idMapper.getUuid('client', clientId),
      'client $clientId',
    );
  }

  /// Resolves tenant and FK UUIDs for quote creation, failing closed rather
  /// than falling back to sentinel org or artist identifiers.
  ({String orgId, String? clientUuid, String artistUuid}) resolveCreateIdentity(
    domain.Quote quote, {
    String? artistUuid,
  }) {
    final orgId = _orgId.trim();
    if (orgId.isEmpty || orgId == 'tester') {
      throw StateError(
        'Cannot create quote without an active shop organization.',
      );
    }

    final clientUuid = resolveClientUuid(quote.clientId);

    String? resolvedArtist;
    if (artistUuid != null && artistUuid.trim().isNotEmpty) {
      resolvedArtist = artistUuid;
    } else if (quote.artistId > 0) {
      resolvedArtist = _idMapper.getUuid('user', quote.artistId);
    } else {
      resolvedArtist = _authUserIdProvider != null
          ? _authUserIdProvider()
          : sb.Supabase.instance.client.auth.currentUser?.id;
    }

    return (
      orgId: orgId,
      clientUuid: clientUuid,
      artistUuid: _requireUuid(resolvedArtist, 'artist ${quote.artistId}'),
    );
  }

  Stream<List<domain.Quote>> watchQuotes({String? orgId}) {
    final resolvedOrgId = (orgId ?? _orgId).trim();
    if (isUnresolvedOrgId(resolvedOrgId)) {
      return pendingOrgStream<List<domain.Quote>>();
    }
    final client = sb.Supabase.instance.client;
    return client
        .from('quotes')
        .stream(primaryKey: ['id'])
        .eq('org_id', resolvedOrgId)
        .asyncMap((data) async {
          final list = <domain.Quote>[];
          for (final row in data) {
            if (row['is_deleted'] == true) continue;
            list.add(await _mapRowToDomain(row, _idMapper));
          }
          return list;
        });
  }

  Stream<domain.Quote?> watchQuoteById(int id) {
    final uuidVal = _idMapper.getUuid('quote', id);
    if (uuidVal == null) {
      return Stream.value(null);
    }
    final client = sb.Supabase.instance.client;
    return client
        .from('quotes')
        .stream(primaryKey: ['id'])
        .eq('id', uuidVal)
        .asyncMap((data) async {
          if (data.isEmpty || data.first['is_deleted'] == true) return null;
          return await _mapRowToDomain(data.first, _idMapper);
        });
  }

  Future<String> createQuote(domain.Quote quote, {String? artistUuid}) async {
    final identity = resolveCreateIdentity(quote, artistUuid: artistUuid);
    final uuidVal = const uuid.Uuid().v4();
    final client = sb.Supabase.instance.client;

    await client.from('quotes').insert({
      'id': uuidVal,
      'org_id': identity.orgId,
      'client_id': identity.clientUuid,
      'artist_id': identity.artistUuid,
      'placement': quote.placement,
      'style': quote.style,
      'is_cover_up': quote.isCoverUp,
      'width': quote.width,
      'height': quote.height,
      'coverage_level': quote.coverageLevel,
      'line_complexity': quote.lineComplexity,
      'shading_complexity': quote.shadingComplexity,
      'color_complexity': quote.colorComplexity,
      'difficulty': quote.difficulty,
      'estimated_hours_low': quote.estimatedHoursLow,
      'estimated_hours_high': quote.estimatedHoursHigh,
      'price_low': quote.priceLow,
      'price_high': quote.priceHigh,
      'shop_minimum': quote.shopMinimum,
      'recommended_deposit': quote.recommendedDeposit,
      'confidence_score': quote.confidenceScore,
      'similar_jobs_count': quote.similarJobsCount,
      'notes': quote.notes ?? '',
      'photo_path': quote.photoPath ?? '',
      'deposit_status': quote.depositStatus,
      'deposit_amount_paid': quote.depositAmountPaid,
      'is_deleted': false,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });

    await _idMapper.registerUuid('quote', uuidVal);
    return uuidVal;
  }

  Future<void> updateQuote(domain.Quote quote) async {
    final uuidVal = _idMapper.getUuid('quote', quote.id);
    if (uuidVal == null) throw Exception('Cannot resolve ID for quote.');

    final clientUuid = resolveClientUuid(quote.clientId);

    final client = sb.Supabase.instance.client;
    await client.from('quotes').update({
      'client_id': clientUuid,
      'placement': quote.placement,
      'style': quote.style,
      'is_cover_up': quote.isCoverUp,
      'width': quote.width,
      'height': quote.height,
      'coverage_level': quote.coverageLevel,
      'line_complexity': quote.lineComplexity,
      'shading_complexity': quote.shadingComplexity,
      'color_complexity': quote.colorComplexity,
      'difficulty': quote.difficulty,
      'estimated_hours_low': quote.estimatedHoursLow,
      'estimated_hours_high': quote.estimatedHoursHigh,
      'price_low': quote.priceLow,
      'price_high': quote.priceHigh,
      'shop_minimum': quote.shopMinimum,
      'recommended_deposit': quote.recommendedDeposit,
      'confidence_score': quote.confidenceScore,
      'similar_jobs_count': quote.similarJobsCount,
      'notes': quote.notes ?? '',
      'photo_path': quote.photoPath ?? '',
      'deposit_status': quote.depositStatus,
      'deposit_amount_paid': quote.depositAmountPaid,
    }).eq('id', uuidVal);
  }

  Future<void> updateDepositStatus({
    required int quoteId,
    required String status,
    required double amountPaid,
  }) async {
    final uuidVal = _idMapper.getUuid('quote', quoteId);
    if (uuidVal == null) throw Exception('Cannot resolve ID for quote.');
    final client = sb.Supabase.instance.client;
    await client.from('quotes').update({
      'deposit_status': status,
      'deposit_amount_paid': amountPaid < 0 ? 0.0 : amountPaid,
    }).eq('id', uuidVal);
  }

  Future<void> markConverted({
    required int quoteId,
    required String appointmentUuid,
  }) async {
    final quoteUuid = _idMapper.getUuid('quote', quoteId);
    if (quoteUuid == null) throw Exception('Cannot resolve ID for quote.');
    final validApptUuid = _requireUuid(appointmentUuid, 'appointment');
    final client = sb.Supabase.instance.client;
    await client.from('quotes').update({
      'converted_appointment_id': validApptUuid,
    }).eq('id', quoteUuid);
  }

  Future<void> deleteQuote(int id) async {
    final uuidVal = _idMapper.getUuid('quote', id);
    if (uuidVal == null) throw Exception('Cannot resolve ID for quote.');

    final client = sb.Supabase.instance.client;
    await client.from('quotes').update({
      'is_deleted': true,
    }).eq('id', uuidVal);
  }

  Future<domain.Quote> _mapRowToDomain(
    Map<String, dynamic> row,
    IdMapper idMapper,
  ) async {
    final uuidVal = row['id'] as String;
    final id = await idMapper.registerUuid('quote', uuidVal);

    final clientUuid = row['client_id'] as String?;
    int? clientId;
    if (clientUuid != null && clientUuid.isNotEmpty) {
      clientId = await idMapper.registerUuid('client', clientUuid);
    }

    final artistUuid = _requireUuid(
      row['artist_id'] as String?,
      'quote $uuidVal artist_id',
    );
    final artistId = await idMapper.registerUuid('user', artistUuid);

    final createdAtStr = row['created_at'] as String;
    final createdAt = DateTime.parse(createdAtStr).toLocal();

    return domain.Quote(
      id: id,
      clientId: clientId,
      artistId: artistId,
      placement: row['placement'] as String? ?? '',
      style: row['style'] as String? ?? '',
      isCoverUp: row['is_cover_up'] as bool? ?? false,
      width: (row['width'] as num?)?.toDouble() ?? 0.0,
      height: (row['height'] as num?)?.toDouble() ?? 0.0,
      coverageLevel: row['coverage_level'] as int? ?? 3,
      lineComplexity: row['line_complexity'] as int? ?? 3,
      shadingComplexity: row['shading_complexity'] as int? ?? 3,
      colorComplexity: row['color_complexity'] as int? ?? 3,
      difficulty: row['difficulty'] as int? ?? 3,
      estimatedHoursLow: (row['estimated_hours_low'] as num?)?.toDouble() ?? 0.0,
      estimatedHoursHigh: (row['estimated_hours_high'] as num?)?.toDouble() ?? 0.0,
      priceLow: (row['price_low'] as num?)?.toDouble() ?? 0.0,
      priceHigh: (row['price_high'] as num?)?.toDouble() ?? 0.0,
      shopMinimum: (row['shop_minimum'] as num?)?.toDouble() ?? 0.0,
      recommendedDeposit: (row['recommended_deposit'] as num?)?.toDouble() ?? 0.0,
      confidenceScore: (row['confidence_score'] as num?)?.toDouble() ?? 0.0,
      similarJobsCount: row['similar_jobs_count'] as int? ?? 0,
      notes: row['notes'] as String?,
      photoPath: row['photo_path'] as String?,
      depositStatus: row['deposit_status'] as String? ?? 'pending',
      depositAmountPaid: (row['deposit_amount_paid'] as num?)?.toDouble() ?? 0.0,
      convertedAppointmentUuid: row['converted_appointment_id'] as String?,
      createdAt: createdAt,
    );
  }
}
