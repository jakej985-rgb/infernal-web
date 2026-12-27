import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'redacted_storage_errors.dart';

class SanitizedImageResult {
  const SanitizedImageResult({required this.bytes, required this.contentType});

  final Uint8List bytes;
  final String contentType;
}

/// Decodes raster images (JPEG/PNG/WebP) strictly in memory and re-encodes
/// without EXIF, GPS, XMP, or embedded thumbnail metadata before ID-scan
/// upload. Does NOT generate or persist thumbnails.
abstract final class SensitiveImageSanitizer {
  static const int maxPixels = 36_000_000; // 36 MP decode bomb guard

  static SanitizedImageResult stripMetadata({
    required Uint8List inputBytes,
    required String detectedMime,
    int maxOutputBytes = 10 * 1024 * 1024,
  }) {
    final img.Image? decoded;
    try {
      decoded = img.decodeImage(inputBytes);
    } catch (_) {
      throw PrivateStorageException(
        code: 'invalid_image',
        message: 'Could not decode the selected image file.',
      );
    }
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw PrivateStorageException(
        code: 'invalid_image',
        message: 'The selected file is not a readable image.',
      );
    }
    if (decoded.width * decoded.height > maxPixels) {
      throw PrivateStorageException(
        code: 'image_too_large',
        message: 'Image dimensions exceed the safety limit.',
      );
    }

    // Bake orientation so rotated phone photos remain upright after EXIF wipe.
    final normalized = img.bakeOrientation(decoded);
    normalized.exif.clear();

    final Uint8List encoded;
    final String outMime;
    switch (detectedMime) {
      case 'image/png':
        encoded = Uint8List.fromList(img.encodePng(normalized));
        outMime = 'image/png';
      case 'image/jpeg':
      case 'image/webp':
      default:
        // Re-encoding via package:image emits clean JPEG bytes with zero EXIF.
        encoded = Uint8List.fromList(img.encodeJpg(normalized, quality: 92));
        outMime = 'image/jpeg';
    }

    if (encoded.isEmpty || encoded.length > maxOutputBytes) {
      throw PrivateStorageException(
        code: 'file_too_large',
        message: 'Processed image exceeds the maximum allowed size.',
      );
    }

    return SanitizedImageResult(bytes: encoded, contentType: outMime);
  }

  /// Best-effort in-place wipe of mutable sensitive byte buffers.
  static void zeroBuffer(Uint8List? buffer) {
    if (buffer == null) return;
    buffer.fillRange(0, buffer.length, 0);
  }
}
