// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'inventory.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$InventoryItem {

 int get id; String get syncId; String get name; String get category; String? get subcategory; String? get brand; Map<String, String> get attributes; String get suppliedBy; String? get lotNumber; DateTime? get expiresAt; double? get unitCost; String? get notes; String? get reorderUrl; double get stockQuantity; double get minimumQuantity; String get unit; String? get supplier; DateTime? get lastOrderedAt; DateTime get updatedAt; bool get isDeleted;
/// Create a copy of InventoryItem
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$InventoryItemCopyWith<InventoryItem> get copyWith => _$InventoryItemCopyWithImpl<InventoryItem>(this as InventoryItem, _$identity);

  /// Serializes this InventoryItem to a JSON map.
  Map<String, dynamic> toJson();


@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is InventoryItem&&(identical(other.id, id) || other.id == id)&&(identical(other.syncId, syncId) || other.syncId == syncId)&&(identical(other.name, name) || other.name == name)&&(identical(other.category, category) || other.category == category)&&(identical(other.subcategory, subcategory) || other.subcategory == subcategory)&&(identical(other.brand, brand) || other.brand == brand)&&const DeepCollectionEquality().equals(other.attributes, attributes)&&(identical(other.suppliedBy, suppliedBy) || other.suppliedBy == suppliedBy)&&(identical(other.lotNumber, lotNumber) || other.lotNumber == lotNumber)&&(identical(other.expiresAt, expiresAt) || other.expiresAt == expiresAt)&&(identical(other.unitCost, unitCost) || other.unitCost == unitCost)&&(identical(other.notes, notes) || other.notes == notes)&&(identical(other.reorderUrl, reorderUrl) || other.reorderUrl == reorderUrl)&&(identical(other.stockQuantity, stockQuantity) || other.stockQuantity == stockQuantity)&&(identical(other.minimumQuantity, minimumQuantity) || other.minimumQuantity == minimumQuantity)&&(identical(other.unit, unit) || other.unit == unit)&&(identical(other.supplier, supplier) || other.supplier == supplier)&&(identical(other.lastOrderedAt, lastOrderedAt) || other.lastOrderedAt == lastOrderedAt)&&(identical(other.updatedAt, updatedAt) || other.updatedAt == updatedAt)&&(identical(other.isDeleted, isDeleted) || other.isDeleted == isDeleted));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode => Object.hashAll([runtimeType,id,syncId,name,category,subcategory,brand,const DeepCollectionEquality().hash(attributes),suppliedBy,lotNumber,expiresAt,unitCost,notes,reorderUrl,stockQuantity,minimumQuantity,unit,supplier,lastOrderedAt,updatedAt,isDeleted]);

@override
String toString() {
  return 'InventoryItem(id: $id, syncId: $syncId, name: $name, category: $category, subcategory: $subcategory, brand: $brand, attributes: $attributes, suppliedBy: $suppliedBy, lotNumber: $lotNumber, expiresAt: $expiresAt, unitCost: $unitCost, notes: $notes, reorderUrl: $reorderUrl, stockQuantity: $stockQuantity, minimumQuantity: $minimumQuantity, unit: $unit, supplier: $supplier, lastOrderedAt: $lastOrderedAt, updatedAt: $updatedAt, isDeleted: $isDeleted)';
}


}

/// @nodoc
abstract mixin class $InventoryItemCopyWith<$Res>  {
  factory $InventoryItemCopyWith(InventoryItem value, $Res Function(InventoryItem) _then) = _$InventoryItemCopyWithImpl;
@useResult
$Res call({
 int id, String syncId, String name, String category, String? subcategory, String? brand, Map<String, String> attributes, String suppliedBy, String? lotNumber, DateTime? expiresAt, double? unitCost, String? notes, String? reorderUrl, double stockQuantity, double minimumQuantity, String unit, String? supplier, DateTime? lastOrderedAt, DateTime updatedAt, bool isDeleted
});




}
/// @nodoc
class _$InventoryItemCopyWithImpl<$Res>
    implements $InventoryItemCopyWith<$Res> {
  _$InventoryItemCopyWithImpl(this._self, this._then);

  final InventoryItem _self;
  final $Res Function(InventoryItem) _then;

/// Create a copy of InventoryItem
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? id = null,Object? syncId = null,Object? name = null,Object? category = null,Object? subcategory = freezed,Object? brand = freezed,Object? attributes = null,Object? suppliedBy = null,Object? lotNumber = freezed,Object? expiresAt = freezed,Object? unitCost = freezed,Object? notes = freezed,Object? reorderUrl = freezed,Object? stockQuantity = null,Object? minimumQuantity = null,Object? unit = null,Object? supplier = freezed,Object? lastOrderedAt = freezed,Object? updatedAt = null,Object? isDeleted = null,}) {
  return _then(_self.copyWith(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,syncId: null == syncId ? _self.syncId : syncId // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,category: null == category ? _self.category : category // ignore: cast_nullable_to_non_nullable
as String,subcategory: freezed == subcategory ? _self.subcategory : subcategory // ignore: cast_nullable_to_non_nullable
as String?,brand: freezed == brand ? _self.brand : brand // ignore: cast_nullable_to_non_nullable
as String?,attributes: null == attributes ? _self.attributes : attributes // ignore: cast_nullable_to_non_nullable
as Map<String, String>,suppliedBy: null == suppliedBy ? _self.suppliedBy : suppliedBy // ignore: cast_nullable_to_non_nullable
as String,lotNumber: freezed == lotNumber ? _self.lotNumber : lotNumber // ignore: cast_nullable_to_non_nullable
as String?,expiresAt: freezed == expiresAt ? _self.expiresAt : expiresAt // ignore: cast_nullable_to_non_nullable
as DateTime?,unitCost: freezed == unitCost ? _self.unitCost : unitCost // ignore: cast_nullable_to_non_nullable
as double?,notes: freezed == notes ? _self.notes : notes // ignore: cast_nullable_to_non_nullable
as String?,reorderUrl: freezed == reorderUrl ? _self.reorderUrl : reorderUrl // ignore: cast_nullable_to_non_nullable
as String?,stockQuantity: null == stockQuantity ? _self.stockQuantity : stockQuantity // ignore: cast_nullable_to_non_nullable
as double,minimumQuantity: null == minimumQuantity ? _self.minimumQuantity : minimumQuantity // ignore: cast_nullable_to_non_nullable
as double,unit: null == unit ? _self.unit : unit // ignore: cast_nullable_to_non_nullable
as String,supplier: freezed == supplier ? _self.supplier : supplier // ignore: cast_nullable_to_non_nullable
as String?,lastOrderedAt: freezed == lastOrderedAt ? _self.lastOrderedAt : lastOrderedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,updatedAt: null == updatedAt ? _self.updatedAt : updatedAt // ignore: cast_nullable_to_non_nullable
as DateTime,isDeleted: null == isDeleted ? _self.isDeleted : isDeleted // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}

}


/// Adds pattern-matching-related methods to [InventoryItem].
extension InventoryItemPatterns on InventoryItem {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _InventoryItem value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _InventoryItem() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _InventoryItem value)  $default,){
final _that = this;
switch (_that) {
case _InventoryItem():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _InventoryItem value)?  $default,){
final _that = this;
switch (_that) {
case _InventoryItem() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( int id,  String syncId,  String name,  String category,  String? subcategory,  String? brand,  Map<String, String> attributes,  String suppliedBy,  String? lotNumber,  DateTime? expiresAt,  double? unitCost,  String? notes,  String? reorderUrl,  double stockQuantity,  double minimumQuantity,  String unit,  String? supplier,  DateTime? lastOrderedAt,  DateTime updatedAt,  bool isDeleted)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _InventoryItem() when $default != null:
return $default(_that.id,_that.syncId,_that.name,_that.category,_that.subcategory,_that.brand,_that.attributes,_that.suppliedBy,_that.lotNumber,_that.expiresAt,_that.unitCost,_that.notes,_that.reorderUrl,_that.stockQuantity,_that.minimumQuantity,_that.unit,_that.supplier,_that.lastOrderedAt,_that.updatedAt,_that.isDeleted);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( int id,  String syncId,  String name,  String category,  String? subcategory,  String? brand,  Map<String, String> attributes,  String suppliedBy,  String? lotNumber,  DateTime? expiresAt,  double? unitCost,  String? notes,  String? reorderUrl,  double stockQuantity,  double minimumQuantity,  String unit,  String? supplier,  DateTime? lastOrderedAt,  DateTime updatedAt,  bool isDeleted)  $default,) {final _that = this;
switch (_that) {
case _InventoryItem():
return $default(_that.id,_that.syncId,_that.name,_that.category,_that.subcategory,_that.brand,_that.attributes,_that.suppliedBy,_that.lotNumber,_that.expiresAt,_that.unitCost,_that.notes,_that.reorderUrl,_that.stockQuantity,_that.minimumQuantity,_that.unit,_that.supplier,_that.lastOrderedAt,_that.updatedAt,_that.isDeleted);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( int id,  String syncId,  String name,  String category,  String? subcategory,  String? brand,  Map<String, String> attributes,  String suppliedBy,  String? lotNumber,  DateTime? expiresAt,  double? unitCost,  String? notes,  String? reorderUrl,  double stockQuantity,  double minimumQuantity,  String unit,  String? supplier,  DateTime? lastOrderedAt,  DateTime updatedAt,  bool isDeleted)?  $default,) {final _that = this;
switch (_that) {
case _InventoryItem() when $default != null:
return $default(_that.id,_that.syncId,_that.name,_that.category,_that.subcategory,_that.brand,_that.attributes,_that.suppliedBy,_that.lotNumber,_that.expiresAt,_that.unitCost,_that.notes,_that.reorderUrl,_that.stockQuantity,_that.minimumQuantity,_that.unit,_that.supplier,_that.lastOrderedAt,_that.updatedAt,_that.isDeleted);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _InventoryItem implements InventoryItem {
  const _InventoryItem({required this.id, this.syncId = '', required this.name, required this.category, this.subcategory, this.brand, final  Map<String, String> attributes = const {}, this.suppliedBy = 'shop', this.lotNumber, this.expiresAt, this.unitCost, this.notes, this.reorderUrl, required this.stockQuantity, required this.minimumQuantity, required this.unit, this.supplier, required this.lastOrderedAt, required this.updatedAt, this.isDeleted = false}): _attributes = attributes;
  factory _InventoryItem.fromJson(Map<String, dynamic> json) => _$InventoryItemFromJson(json);

@override final  int id;
@override@JsonKey() final  String syncId;
@override final  String name;
@override final  String category;
@override final  String? subcategory;
@override final  String? brand;
 final  Map<String, String> _attributes;
@override@JsonKey() Map<String, String> get attributes {
  if (_attributes is EqualUnmodifiableMapView) return _attributes;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_attributes);
}

@override@JsonKey() final  String suppliedBy;
@override final  String? lotNumber;
@override final  DateTime? expiresAt;
@override final  double? unitCost;
@override final  String? notes;
@override final  String? reorderUrl;
@override final  double stockQuantity;
@override final  double minimumQuantity;
@override final  String unit;
@override final  String? supplier;
@override final  DateTime? lastOrderedAt;
@override final  DateTime updatedAt;
@override@JsonKey() final  bool isDeleted;

/// Create a copy of InventoryItem
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$InventoryItemCopyWith<_InventoryItem> get copyWith => __$InventoryItemCopyWithImpl<_InventoryItem>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$InventoryItemToJson(this, );
}

@override
bool operator ==(Object other) {
  return identical(this, other) || (other.runtimeType == runtimeType&&other is _InventoryItem&&(identical(other.id, id) || other.id == id)&&(identical(other.syncId, syncId) || other.syncId == syncId)&&(identical(other.name, name) || other.name == name)&&(identical(other.category, category) || other.category == category)&&(identical(other.subcategory, subcategory) || other.subcategory == subcategory)&&(identical(other.brand, brand) || other.brand == brand)&&const DeepCollectionEquality().equals(other._attributes, _attributes)&&(identical(other.suppliedBy, suppliedBy) || other.suppliedBy == suppliedBy)&&(identical(other.lotNumber, lotNumber) || other.lotNumber == lotNumber)&&(identical(other.expiresAt, expiresAt) || other.expiresAt == expiresAt)&&(identical(other.unitCost, unitCost) || other.unitCost == unitCost)&&(identical(other.notes, notes) || other.notes == notes)&&(identical(other.reorderUrl, reorderUrl) || other.reorderUrl == reorderUrl)&&(identical(other.stockQuantity, stockQuantity) || other.stockQuantity == stockQuantity)&&(identical(other.minimumQuantity, minimumQuantity) || other.minimumQuantity == minimumQuantity)&&(identical(other.unit, unit) || other.unit == unit)&&(identical(other.supplier, supplier) || other.supplier == supplier)&&(identical(other.lastOrderedAt, lastOrderedAt) || other.lastOrderedAt == lastOrderedAt)&&(identical(other.updatedAt, updatedAt) || other.updatedAt == updatedAt)&&(identical(other.isDeleted, isDeleted) || other.isDeleted == isDeleted));
}

@JsonKey(includeFromJson: false, includeToJson: false)
@override
int get hashCode => Object.hashAll([runtimeType,id,syncId,name,category,subcategory,brand,const DeepCollectionEquality().hash(_attributes),suppliedBy,lotNumber,expiresAt,unitCost,notes,reorderUrl,stockQuantity,minimumQuantity,unit,supplier,lastOrderedAt,updatedAt,isDeleted]);

@override
String toString() {
  return 'InventoryItem(id: $id, syncId: $syncId, name: $name, category: $category, subcategory: $subcategory, brand: $brand, attributes: $attributes, suppliedBy: $suppliedBy, lotNumber: $lotNumber, expiresAt: $expiresAt, unitCost: $unitCost, notes: $notes, reorderUrl: $reorderUrl, stockQuantity: $stockQuantity, minimumQuantity: $minimumQuantity, unit: $unit, supplier: $supplier, lastOrderedAt: $lastOrderedAt, updatedAt: $updatedAt, isDeleted: $isDeleted)';
}


}

/// @nodoc
abstract mixin class _$InventoryItemCopyWith<$Res> implements $InventoryItemCopyWith<$Res> {
  factory _$InventoryItemCopyWith(_InventoryItem value, $Res Function(_InventoryItem) _then) = __$InventoryItemCopyWithImpl;
@override @useResult
$Res call({
 int id, String syncId, String name, String category, String? subcategory, String? brand, Map<String, String> attributes, String suppliedBy, String? lotNumber, DateTime? expiresAt, double? unitCost, String? notes, String? reorderUrl, double stockQuantity, double minimumQuantity, String unit, String? supplier, DateTime? lastOrderedAt, DateTime updatedAt, bool isDeleted
});




}
/// @nodoc
class __$InventoryItemCopyWithImpl<$Res>
    implements _$InventoryItemCopyWith<$Res> {
  __$InventoryItemCopyWithImpl(this._self, this._then);

  final _InventoryItem _self;
  final $Res Function(_InventoryItem) _then;

/// Create a copy of InventoryItem
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? id = null,Object? syncId = null,Object? name = null,Object? category = null,Object? subcategory = freezed,Object? brand = freezed,Object? attributes = null,Object? suppliedBy = null,Object? lotNumber = freezed,Object? expiresAt = freezed,Object? unitCost = freezed,Object? notes = freezed,Object? reorderUrl = freezed,Object? stockQuantity = null,Object? minimumQuantity = null,Object? unit = null,Object? supplier = freezed,Object? lastOrderedAt = freezed,Object? updatedAt = null,Object? isDeleted = null,}) {
  return _then(_InventoryItem(
id: null == id ? _self.id : id // ignore: cast_nullable_to_non_nullable
as int,syncId: null == syncId ? _self.syncId : syncId // ignore: cast_nullable_to_non_nullable
as String,name: null == name ? _self.name : name // ignore: cast_nullable_to_non_nullable
as String,category: null == category ? _self.category : category // ignore: cast_nullable_to_non_nullable
as String,subcategory: freezed == subcategory ? _self.subcategory : subcategory // ignore: cast_nullable_to_non_nullable
as String?,brand: freezed == brand ? _self.brand : brand // ignore: cast_nullable_to_non_nullable
as String?,attributes: null == attributes ? _self._attributes : attributes // ignore: cast_nullable_to_non_nullable
as Map<String, String>,suppliedBy: null == suppliedBy ? _self.suppliedBy : suppliedBy // ignore: cast_nullable_to_non_nullable
as String,lotNumber: freezed == lotNumber ? _self.lotNumber : lotNumber // ignore: cast_nullable_to_non_nullable
as String?,expiresAt: freezed == expiresAt ? _self.expiresAt : expiresAt // ignore: cast_nullable_to_non_nullable
as DateTime?,unitCost: freezed == unitCost ? _self.unitCost : unitCost // ignore: cast_nullable_to_non_nullable
as double?,notes: freezed == notes ? _self.notes : notes // ignore: cast_nullable_to_non_nullable
as String?,reorderUrl: freezed == reorderUrl ? _self.reorderUrl : reorderUrl // ignore: cast_nullable_to_non_nullable
as String?,stockQuantity: null == stockQuantity ? _self.stockQuantity : stockQuantity // ignore: cast_nullable_to_non_nullable
as double,minimumQuantity: null == minimumQuantity ? _self.minimumQuantity : minimumQuantity // ignore: cast_nullable_to_non_nullable
as double,unit: null == unit ? _self.unit : unit // ignore: cast_nullable_to_non_nullable
as String,supplier: freezed == supplier ? _self.supplier : supplier // ignore: cast_nullable_to_non_nullable
as String?,lastOrderedAt: freezed == lastOrderedAt ? _self.lastOrderedAt : lastOrderedAt // ignore: cast_nullable_to_non_nullable
as DateTime?,updatedAt: null == updatedAt ? _self.updatedAt : updatedAt // ignore: cast_nullable_to_non_nullable
as DateTime,isDeleted: null == isDeleted ? _self.isDeleted : isDeleted // ignore: cast_nullable_to_non_nullable
as bool,
  ));
}


}

// dart format on
