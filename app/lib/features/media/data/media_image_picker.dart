import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

/// One image selected from the device gallery.
class PickedMediaImage {
  final String name;
  final Uint8List bytes;

  const PickedMediaImage({required this.name, required this.bytes});
}

/// Device image picker boundary. Widget tests replace this with a fake so
/// upload and replacement flows can run without the platform picker.
abstract class MediaImagePicker {
  Future<PickedMediaImage?> pickImage();
}

class GalleryMediaImagePicker implements MediaImagePicker {
  @override
  Future<PickedMediaImage?> pickImage() async {
    final XFile? picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
    );
    if (picked == null) return null;
    return PickedMediaImage(
      name: picked.name,
      bytes: await picked.readAsBytes(),
    );
  }
}

final mediaImagePickerProvider = Provider<MediaImagePicker>(
  (ref) => GalleryMediaImagePicker(),
);
