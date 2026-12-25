import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:infernal_ink_steel/features/media/data/image_optimizer.dart';
import 'package:infernal_ink_steel/features/media/domain/media_models.dart';

Uint8List _samplePng(int width, int height, {int seed = 0}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(20 + seed % 100, 30, 40));
  img.drawRect(
    image,
    x1: 0,
    y1: 0,
    x2: width - 1,
    y2: height - 1,
    color: img.ColorRgb8(200, 120, 40),
    thickness: 4,
  );
  img.drawLine(
    image,
    x1: 0,
    y1: 0,
    x2: width - 1,
    y2: height - 1,
    color: img.ColorRgb8(255, 255, 255),
    thickness: 2,
  );
  return img.encodePng(image);
}

bool _isWebP(Uint8List bytes) {
  if (bytes.length < 12) return false;
  final header = String.fromCharCodes(bytes.sublist(0, 4));
  final format = String.fromCharCodes(bytes.sublist(8, 12));
  return header == 'RIFF' && format == 'WEBP';
}

void main() {
  group('ImageOptimizer', () {
    test('resizes oversized portfolio images and makes a grid thumbnail', () {
      final input = _samplePng(700, 350);
      const optimizer = ImageOptimizer(
        maxDimension: 400,
        thumbnailDimension: 120,
      );

      final result = optimizer.optimize(
        input,
        category: MediaCategory.portfolio,
      );

      expect(result.width, 400);
      expect(result.height, 200);
      expect(result.thumbnailWidth, 120);
      expect(result.thumbnailHeight, 60);
      expect(result.contentType, 'image/webp');
      expect(_isWebP(result.originalBytes), isTrue);
      expect(_isWebP(result.thumbnailBytes), isTrue);
      expect(
        result.thumbnailBytes.length,
        lessThan(result.originalBytes.length),
      );

      final decoded = img.decodeWebP(result.originalBytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 400);
      expect(decoded.height, 200);
      final thumb = img.decodeWebP(result.thumbnailBytes);
      expect(thumb, isNotNull);
      expect(thumb!.width, 120);
    });

    test('uses the default 2560 px long-edge limit for portfolio images', () {
      const optimizer = ImageOptimizer();
      expect(optimizer.maxDimension, 2560);
      expect(optimizer.thumbnailDimension, 480);

      final result = optimizer.optimize(
        _samplePng(2700, 100),
        category: MediaCategory.portfolio,
      );
      expect(result.width, 2560);
      expect(result.height, greaterThan(0));
      expect(result.height, lessThanOrEqualTo(2560));
      expect(result.thumbnailWidth, 480);
    });

    test('keeps client photos at or below 1600 px even in a large shop', () {
      final result = const ImageOptimizer(
        maxDimension: 2560,
        thumbnailDimension: 480,
      ).optimize(_samplePng(1800, 60), category: MediaCategory.clientPhoto);

      expect(result.width, 1600);
      expect(result.thumbnailWidth, 480);
    });

    test(
      'does not upscale small images and leaves the original bytes intact',
      () {
        final input = _samplePng(64, 48);
        const optimizer = ImageOptimizer();

        final result = optimizer.optimize(
          input,
          category: MediaCategory.artistPortfolio,
        );

        expect(result.width, 64);
        expect(result.height, 48);
        expect(result.thumbnailWidth, 64);
        expect(result.thumbnailHeight, 48);
        expect(_isWebP(result.originalBytes), isTrue);
        // The input buffer is not modified by optimization.
        final stillPng = img.decodePng(input);
        expect(stillPng, isNotNull);
        expect(stillPng!.width, 64);
      },
    );

    test('rejects corrupt and empty files with a clear error', () {
      const optimizer = ImageOptimizer();
      expect(
        () => optimizer.optimize(Uint8List.fromList([1, 2, 3, 4, 5])),
        throwsA(isA<ImageOptimizationException>()),
      );
      expect(
        () => optimizer.optimize(Uint8List(0)),
        throwsA(
          isA<ImageOptimizationException>().having(
            (error) => error.message,
            'message',
            contains('empty'),
          ),
        ),
      );
      expect(
        () => optimizer.optimize(
          Uint8List.fromList('not an image at all'.codeUnits),
        ),
        throwsA(
          isA<ImageOptimizationException>().having(
            (error) => error.message,
            'message',
            contains('not a supported image'),
          ),
        ),
      );
    });
  });
}
