// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'stats_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(shopOverviewStats)
final shopOverviewStatsProvider = ShopOverviewStatsProvider._();

final class ShopOverviewStatsProvider
    extends
        $FunctionalProvider<
          AsyncValue<ShopOverviewStats>,
          ShopOverviewStats,
          Stream<ShopOverviewStats>
        >
    with
        $FutureModifier<ShopOverviewStats>,
        $StreamProvider<ShopOverviewStats> {
  ShopOverviewStatsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'shopOverviewStatsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$shopOverviewStatsHash();

  @$internal
  @override
  $StreamProviderElement<ShopOverviewStats> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<ShopOverviewStats> create(Ref ref) {
    return shopOverviewStats(ref);
  }
}

String _$shopOverviewStatsHash() => r'e14c260213d3e8dc03bdc8ff7b7e98cb6452a33d';
