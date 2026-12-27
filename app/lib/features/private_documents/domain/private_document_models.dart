enum PrivateDocumentType {
  consentForm('consent_form', 'Consent Form'),
  waiver('waiver', 'Waiver'),
  aftercareForm('aftercare_form', 'Aftercare Form'),
  intakeForm('intake_form', 'Intake Form'),
  custom('custom', 'Custom');

  const PrivateDocumentType(this.wireValue, this.label);

  final String wireValue;
  final String label;

  static PrivateDocumentType fromWire(Object? raw) {
    final value = raw is String ? raw.trim() : '';
    for (final t in values) {
      if (t.wireValue == value) return t;
    }
    return PrivateDocumentType.custom;
  }
}

/// Strict metadata DTO for private documents. Never contains storage object
/// keys, provider identifiers, bucket names, or signed URLs.
class PrivateDocumentMetadata {
  const PrivateDocumentMetadata({
    required this.id,
    required this.clientId,
    this.clientDeleted = false,
    this.appointmentId,
    required this.documentType,
    required this.title,
    this.notes = '',
    required this.originalFilename,
    required this.contentType,
    required this.fileSizeBytes,
    this.uploadedBy,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String clientId;
  final bool clientDeleted;
  final String? appointmentId;
  final PrivateDocumentType documentType;
  final String title;
  final String notes;
  final String originalFilename;
  final String contentType;
  final int fileSizeBytes;
  final String? uploadedBy;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  bool get isImage => contentType.startsWith('image/');
  bool get isPdf => contentType == 'application/pdf';

  factory PrivateDocumentMetadata.fromJson(Map<String, dynamic> json) {
    return PrivateDocumentMetadata(
      id: json['id'] as String? ?? '',
      clientId: json['clientId'] as String? ?? '',
      clientDeleted: json['clientDeleted'] == true,
      appointmentId: json['appointmentId'] as String?,
      documentType: PrivateDocumentType.fromWire(json['documentType']),
      title: json['title'] as String? ?? '',
      notes: json['notes'] as String? ?? '',
      originalFilename: json['originalFilename'] as String? ?? 'document',
      contentType: json['contentType'] as String? ?? 'application/octet-stream',
      fileSizeBytes: _asInt(json['fileSizeBytes']),
      uploadedBy: json['uploadedBy'] as String?,
      createdAt: _asDate(json['createdAt']),
      updatedAt: _asDate(json['updatedAt']),
    );
  }
}

class PrivateDocumentUploadReservation {
  const PrivateDocumentUploadReservation({
    this.alreadyCompleted = false,
    required this.documentId,
    this.sessionId,
    this.uploadUrl,
    this.uploadHeaders = const {},
    this.signedContentLengthBytes,
    this.uploadUrlExpiresAt,
  });

  final bool alreadyCompleted;
  final String documentId;
  final String? sessionId;
  final String? uploadUrl;
  final Map<String, String> uploadHeaders;
  final int? signedContentLengthBytes;
  final DateTime? uploadUrlExpiresAt;
}

class PrivateDocumentDownloadGrant {
  const PrivateDocumentDownloadGrant({
    required this.documentId,
    required this.url,
    required this.contentType,
    required this.fileSizeBytes,
    required this.originalFilename,
    this.expiresAt,
  });

  final String documentId;
  final String url;
  final String contentType;
  final int fileSizeBytes;
  final String originalFilename;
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
