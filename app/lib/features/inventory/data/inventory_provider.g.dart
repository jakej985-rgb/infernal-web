// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'inventory_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(inventoryItems)
final inventoryItemsProvider = InventoryItemsProvider._();

final class InventoryItemsProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<domain.InventoryItem>>,
          List<domain.InventoryItem>,
          Stream<List<domain.InventoryItem>>
        >
    with
        $FutureModifier<List<domain.InventoryItem>>,
        $StreamProvider<List<domain.InventoryItem>> {
  InventoryItemsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inventoryItemsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$inventoryItemsHash();

  @$internal
  @override
  $StreamProviderElement<List<domain.InventoryItem>> $createElement(
    $ProviderPointer pointer,
  ) => $StreamProviderElement(pointer);

  @override
  Stream<List<domain.InventoryItem>> create(Ref ref) {
    return inventoryItems(ref);
  }
}

String _$inventoryItemsHash() => r'b9e8e388f2f99db8bede94cb38ff6c2996208b24';

@ProviderFor(InventoryActions)
final inventoryActionsProvider = InventoryActionsProvider._();

final class InventoryActionsProvider
    extends $AsyncNotifierProvider<InventoryActions, void> {
  InventoryActionsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'inventoryActionsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$inventoryActionsHash();

  @$internal
  @override
  InventoryActions create() => InventoryActions();
}

String _$inventoryActionsHash() => r'86264c264b5cde5bec1e1d101728890e2c82b081';

abstract class _$InventoryActions extends $AsyncNotifier<void> {
  FutureOr<void> build();
  @$mustCallSuper
  @override
  void runBuild() {
    final ref = this.ref as $Ref<AsyncValue<void>, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<void>, void>,
              AsyncValue<void>,
              Object?,
              Object?
            >;
    element.handleCreate(ref, build);
  }
}
