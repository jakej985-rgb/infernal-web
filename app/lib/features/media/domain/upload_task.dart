import 'media_models.dart';

/// Lifecycle of one queued upload. These states are persisted locally so the
/// queue survives refreshes, app restarts and offline periods.
enum UploadTaskStatus {
  pending('pending', 'Pending'),
  uploading('uploading', 'Uploading'),
  uploaded('uploaded', 'Uploaded'),
  failed('failed', 'Failed'),
  cancelled('cancelled', 'Cancelled');

  const UploadTaskStatus(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static UploadTaskStatus fromWire(Object? value) {
    for (final status in UploadTaskStatus.values) {
      if (status.wireValue == value) return status;
    }
    return UploadTaskStatus.pending;
  }
}

const Object _unset = Object();

/// One image waiting to be uploaded. The local bytes live next to this record
/// in the queue store until the upload succeeds or is cancelled.
class UploadTask {
  final String id;
  final String orgId;

  /// Local identity of the signed-in user who queued this upload. Tasks are
  /// only processed while this owner and [orgId] still match the active
  /// account, so another user on a shared device never uploads them.
  final String ownerId;
  final MediaCategory category;
  final String? entityId;
  final String fileName;
  final int width;
  final int height;
  final int expectedSizeBytes;
  final int thumbnailSizeBytes;
  final UploadTaskStatus status;
  final String? error;
  final String? errorCode;
  final bool autoRetry;
  final int attempts;
  final String? sessionId;
  final String? remoteMediaId;
  final String? replacementMediaId;
  final DateTime? nextRetryAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  const UploadTask({
    required this.id,
    required this.orgId,
    this.ownerId = '',
    required this.category,
    required this.entityId,
    required this.fileName,
    required this.width,
    required this.height,
    required this.expectedSizeBytes,
    required this.thumbnailSizeBytes,
    required this.status,
    required this.error,
    required this.errorCode,
    required this.autoRetry,
    required this.attempts,
    required this.sessionId,
    required this.remoteMediaId,
    required this.replacementMediaId,
    required this.nextRetryAt,
    required this.createdAt,
    required this.updatedAt,
  });

  int get totalSizeBytes => expectedSizeBytes + thumbnailSizeBytes;

  bool get isActive =>
      status == UploadTaskStatus.pending ||
      status == UploadTaskStatus.uploading;

  bool get canRetry =>
      (status == UploadTaskStatus.failed ||
          status == UploadTaskStatus.cancelled) &&
      (errorCode != 'local_file_missing' && errorCode != 'cancelled');

  bool get canCancel =>
      status == UploadTaskStatus.pending ||
      status == UploadTaskStatus.failed ||
      status == UploadTaskStatus.uploading;

  bool get canDismiss =>
      status == UploadTaskStatus.uploaded ||
      status == UploadTaskStatus.cancelled;

  UploadTask copyWith({
    String? ownerId,
    UploadTaskStatus? status,
    Object? error = _unset,
    Object? errorCode = _unset,
    bool? autoRetry,
    int? attempts,
    Object? sessionId = _unset,
    Object? remoteMediaId = _unset,
    Object? nextRetryAt = _unset,
    DateTime? updatedAt,
  }) {
    return UploadTask(
      id: id,
      orgId: orgId,
      ownerId: ownerId ?? this.ownerId,
      category: category,
      entityId: entityId,
      fileName: fileName,
      width: width,
      height: height,
      expectedSizeBytes: expectedSizeBytes,
      thumbnailSizeBytes: thumbnailSizeBytes,
      status: status ?? this.status,
      error: identical(error, _unset) ? this.error : error as String?,
      errorCode: identical(errorCode, _unset)
          ? this.errorCode
          : errorCode as String?,
      autoRetry: autoRetry ?? this.autoRetry,
      attempts: attempts ?? this.attempts,
      sessionId: identical(sessionId, _unset)
          ? this.sessionId
          : sessionId as String?,
      remoteMediaId: identical(remoteMediaId, _unset)
          ? this.remoteMediaId
          : remoteMediaId as String?,
      replacementMediaId: replacementMediaId,
      nextRetryAt: identical(nextRetryAt, _unset)
          ? this.nextRetryAt
          : nextRetryAt as DateTime?,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'orgId': orgId,
    'ownerId': ownerId,
    'category': category.wireValue,
    'entityId': entityId,
    'fileName': fileName,
    'width': width,
    'height': height,
    'expectedSizeBytes': expectedSizeBytes,
    'thumbnailSizeBytes': thumbnailSizeBytes,
    'status': status.wireValue,
    'error': error,
    'errorCode': errorCode,
    'autoRetry': autoRetry,
    'attempts': attempts,
    'sessionId': sessionId,
    'remoteMediaId': remoteMediaId,
    'replacementMediaId': replacementMediaId,
    'nextRetryAt': nextRetryAt?.toIso8601String(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
  };

  factory UploadTask.fromJson(Map<String, dynamic> json) {
    DateTime parse(Object? value, DateTime fallback) {
      if (value is String) {
        return DateTime.tryParse(value)?.toLocal() ?? fallback;
      }
      return fallback;
    }

    final now = DateTime.now();
    final createdAt = parse(json['createdAt'], now);
    final rawNextRetry = json['nextRetryAt'];
    return UploadTask(
      id: json['id'] as String? ?? '',
      orgId: json['orgId'] as String? ?? '',
      ownerId: json['ownerId'] as String? ?? '',
      category: MediaCategory.fromWire(json['category']),
      entityId: json['entityId'] as String?,
      fileName: json['fileName'] as String? ?? 'image.webp',
      width: (json['width'] as num?)?.toInt() ?? 0,
      height: (json['height'] as num?)?.toInt() ?? 0,
      expectedSizeBytes: (json['expectedSizeBytes'] as num?)?.toInt() ?? 0,
      thumbnailSizeBytes: (json['thumbnailSizeBytes'] as num?)?.toInt() ?? 0,
      status: UploadTaskStatus.fromWire(json['status']),
      error: json['error'] as String?,
      errorCode: json['errorCode'] as String?,
      autoRetry: json['autoRetry'] == true,
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      sessionId: json['sessionId'] as String?,
      remoteMediaId: json['remoteMediaId'] as String?,
      replacementMediaId: json['replacementMediaId'] as String?,
      nextRetryAt: rawNextRetry is String
          ? DateTime.tryParse(rawNextRetry)?.toLocal()
          : null,
      createdAt: createdAt,
      updatedAt: parse(json['updatedAt'], createdAt),
    );
  }
}
