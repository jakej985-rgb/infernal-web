import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;

import '../domain/media_models.dart';

/// Thrown when a picked file cannot be decoded as an image.
class ImageOptimizationException implements Exception {
  final String message;

  const ImageOptimizationException(this.message);

  @override
  String toString() => message;
}

/// Resizes oversized images and encodes the original + grid thumbnail as WebP
/// on the device. The original bytes are only replaced after a successful
/// encode, so a failed optimization never destroys the user's file.
class ImageOptimizer {
  final int maxDimension;
  final int thumbnailDimension;
  final int quality;
  final int thumbnailQuality;

  const ImageOptimizer({
    this.maxDimension = 2560,
    this.thumbnailDimension = 480,
    this.quality = 82,
    this.thumbnailQuality = 72,
  });

  /// Client photos stay a little smaller (1600 px) to save shop storage; all
  /// other categories (including stencils) use up to 2560 px on the long edge.
  int _maxDimensionFor(MediaCategory category) {
    return switch (category) {
      MediaCategory.clientPhoto => 1600,
      MediaCategory.appointmentImage ||
      MediaCategory.portfolio ||
      MediaCategory.artistPortfolio => maxDimension,
    };
  }

  OptimizedImage optimize(Uint8List input, {MediaCategory? category}) {
    if (input.isEmpty) {
      throw const ImageOptimizationException('The selected file is empty.');
    }
    final img.Image? decoded;
    try {
      decoded = img.decodeImage(input);
    } catch (_) {
      throw const ImageOptimizationException(
        'This file is not a supported image. Choose a JPG, PNG, GIF or WebP image.',
      );
    }
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      throw const ImageOptimizationException(
        'This file is not a supported image. Choose a JPG, PNG, GIF or WebP image.',
      );
    }

    final oriented = img.bakeOrientation(decoded);
    final limit = _maxDimensionFor(category ?? MediaCategory.portfolio);
    final sized = _fit(oriented, limit);
    final thumbSource = _fit(sized, thumbnailDimension);

    final Uint8List originalBytes;
    final Uint8List thumbnailBytes;
    try {
      // `lossless: false` is required: the image package defaults WebP to
      // lossless, which would make photos much larger than the originals.
      originalBytes = img.encodeWebP(
        sized,
        lossless: false,
        quality: quality,
        method: 4,
      );
      thumbnailBytes = img.encodeWebP(
        thumbSource,
        lossless: false,
        quality: thumbnailQuality,
        method: 4,
      );
    } catch (_) {
      throw const ImageOptimizationException(
        'Could not process this image. Try a different file.',
      );
    }
    if (originalBytes.isEmpty || thumbnailBytes.isEmpty) {
      throw const ImageOptimizationException(
        'Could not process this image. Try a different file.',
      );
    }

    return OptimizedImage(
      originalBytes: originalBytes,
      thumbnailBytes: thumbnailBytes,
      width: sized.width,
      height: sized.height,
      thumbnailWidth: thumbSource.width,
      thumbnailHeight: thumbSource.height,
      contentType: 'image/webp',
    );
  }

  img.Image _fit(img.Image source, int max) {
    if (source.width <= max && source.height <= max) return source;
    if (source.width >= source.height) {
      return img.copyResize(
        source,
        width: max,
        interpolation: img.Interpolation.average,
      );
    }
    return img.copyResize(
      source,
      height: max,
      interpolation: img.Interpolation.average,
    );
  }
}

final imageOptimizerProvider = Provider<ImageOptimizer>(
  (ref) => const ImageOptimizer(),
);
