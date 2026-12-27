import 'dart:typed_data';

/// Client-side pre-flight magic-byte check. NOT a security boundary and NOT
/// antivirus — server-side Edge Function verification performs authoritative
/// validation. Exists strictly to fail fast on wrong formats (e.g., HEIC).
abstract final class FileMagicValidator {
  static const int maxPrivateDocBytes = 20 * 1024 * 1024;
  static const int maxIdScanBytes = 10 * 1024 * 1024;

  static const Set<String> idScanMimeTypes = {
    'image/jpeg',
    'image/png',
    'image/webp',
  };

  /// Detects MIME strictly from file bytes (never filename extension).
  /// Explicitly returns `null` for HEIC/HEIF (`ftyp`) and unknown formats.
  static String? detectMimeType(Uint8List bytes, {bool allowPdf = false}) {
    if (bytes.length < 12) return null;

    // Reject ISO BMFF containers (HEIC/HEIF/AVIF/MP4) explicitly.
    if (bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      return null;
    }

    // JPEG: SOI (FF D8 FF) + EOI near tail (FF D9).
    if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      if (_hasJpegEoi(bytes)) return 'image/jpeg';
      return null;
    }

    // PNG: 8-byte signature + IEND chunk near end.
    if (bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A &&
        bytes[12] == 0x49 &&
        bytes[13] == 0x48 &&
        bytes[14] == 0x44 &&
        bytes[15] == 0x52) {
      if (_hasPngIend(bytes)) return 'image/png';
      return null;
    }

    // WebP: RIFF <size> WEBP <chunk>.
    if (bytes.length >= 20 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }

    // PDF: only accepted when explicitly enabled (D8/D9).
    if (allowPdf &&
        bytes.length >= 16 &&
        bytes[0] == 0x25 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x44 &&
        bytes[3] == 0x46 &&
        bytes[4] == 0x2D &&
        bytes[5] == 0x31 &&
        bytes[6] == 0x2E) {
      final tailStart = bytes.length > 1024 ? bytes.length - 1024 : 0;
      final tail = String.fromCharCodes(bytes.sublist(tailStart));
      if (tail.contains('%%EOF')) return 'application/pdf';
    }

    return null;
  }

  static bool _hasJpegEoi(Uint8List bytes) {
    final start = bytes.length > 16 ? bytes.length - 16 : 0;
    for (var i = bytes.length - 2; i >= start; i--) {
      if (bytes[i] == 0xFF && bytes[i + 1] == 0xD9) return true;
    }
    return false;
  }

  static bool _hasPngIend(Uint8List bytes) {
    final start = bytes.length > 24 ? bytes.length - 24 : 0;
    for (var i = bytes.length - 8; i >= start; i--) {
      if (bytes[i] == 0x49 &&
          bytes[i + 1] == 0x45 &&
          bytes[i + 2] == 0x4E &&
          bytes[i + 3] == 0x44 &&
          bytes[i + 4] == 0xAE &&
          bytes[i + 5] == 0x42 &&
          bytes[i + 6] == 0x60 &&
          bytes[i + 7] == 0x82) {
        return true;
      }
    }
    return false;
  }
}
