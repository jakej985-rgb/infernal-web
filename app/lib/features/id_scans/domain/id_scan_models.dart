enum IdDocumentType {
  governmentId('government_id', 'Government ID'),
  driversLicense('drivers_license', "Driver's License"),
  passport('passport', 'Passport'),
  stateId('state_id', 'State ID'),
  militaryId('military_id', 'Military ID'),
  otherOfficialId('other_official_id', 'Other Official ID');

  const IdDocumentType(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static IdDocumentType fromWire(Object? raw) {
    final value = raw is String ? raw.trim() : '';
    for (final t in values) {
      if (t.wireValue == value) return t;
    }
    return IdDocumentType.governmentId;
  }
}

enum IdScanSide {
  front('front', 'Front'),
  back('back', 'Back'),
  single('single', 'Single');

  const IdScanSide(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static IdScanSide fromWire(Object? raw) {
    final value = raw is String ? raw.trim() : '';
    for (final s in values) {
      if (s.wireValue == value) return s;
    }
    return IdScanSide.single;
  }
}

/// Strict metadata DTO for ID scans. Never contains object keys, filenames,
/// bucket identifiers, provider IDs, ID numbers, or signed URLs.
class IdScanMetadata {
  const IdScanMetadata({
    required this.id,
    required this.clientId,
    this.clientDeleted = false,
    required this.idDocumentType,
    required this.scanSide,
    required this.contentType,
    required this.fileSizeBytes,
    this.uploadedBy,
    this.retentionExpiresAt,
    this.legalHold = false,
    this.legalHoldReason,
    this.createdAt,
  });

  final String id;
  final String clientId;
  final bool clientDeleted;
  final IdDocumentType idDocumentType;
  final IdScanSide scanSide;
  final String contentType;
  final int fileSizeBytes;
  final String? uploadedBy;
  final DateTime? retentionExpiresAt;
  final bool legalHold;
  final String? legalHoldReason;
  final DateTime? createdAt;

  factory IdScanMetadata.fromJson(Map<String, dynamic> json) {
    return IdScanMetadata(
      id: json['id'] as String? ?? '',
      clientId: json['clientId'] as String? ?? '',
      clientDeleted: json['clientDeleted'] == true,
      idDocumentType: IdDocumentType.fromWire(json['idDocumentType']),
      scanSide: IdScanSide.fromWire(json['scanSide']),
      contentType: json['contentType'] as String? ?? 'image/jpeg',
      fileSizeBytes: _asInt(json['fileSizeBytes']),
      uploadedBy: json['uploadedBy'] as String?,
      retentionExpiresAt: _asDate(json['retentionExpiresAt']),
      legalHold: json['legalHold'] == true,
      legalHoldReason: json['legalHoldReason'] as String?,
      createdAt: _asDate(json['createdAt']),
    );
  }
}

class IdScanDownloadGrant {
  const IdScanDownloadGrant({
    required this.idScanId,
    required this.url,
    required this.contentType,
    required this.fileSizeBytes,
    this.expiresAt,
  });

  final String idScanId;
  final String url;
  final String contentType;
  final int fileSizeBytes;
  final DateTime? expiresAt;
}

int _asInt(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

DateTime? _asDate(Object? v) =>
    v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;
