// Where receipt photos come from (docs/platform-contract.md, "Camera and photos"). The Scan tab only
// knows this interface; the default is image_picker. A VisionKit document scanner (iOS) may later
// implement capture() without changing the Scan tab.
import 'package:image_picker/image_picker.dart' as ip;

abstract class ImageSource {
  /// One photo from the camera (rear camera); empty if the user cancelled. Multi-shot ("Take
  /// another?") is the Scan tab's loop around this call.
  Future<List<String>> capture();

  /// Photos the user chooses from the library (several at once); empty if cancelled.
  Future<List<String>> choose();
}

/// image_picker: never resized or recompressed by us (imageQuality, maxWidth and maxHeight stay null),
/// and no photo-library metadata permission (requestFullMetadata: false). On iOS (image_picker_ios
/// 0.8.13) a library pick still arrives as JPEG (HEIC and other formats re-encoded) or PNG, with the
/// original metadata, GPS included: every stored copy goes through gpsFreeImage (exif_gps.dart).
class PickerImageSource implements ImageSource {
  PickerImageSource([ip.ImagePicker? picker]) : _picker = picker ?? ip.ImagePicker();
  final ip.ImagePicker _picker;

  @override
  Future<List<String>> capture() async {
    final f = await _picker.pickImage(
      source: ip.ImageSource.camera,
      preferredCameraDevice: ip.CameraDevice.rear,
      requestFullMetadata: false,
    );
    return f == null ? const [] : [f.path];
  }

  @override
  Future<List<String>> choose() async {
    final files = await _picker.pickMultiImage(requestFullMetadata: false);
    return [for (final f in files) f.path];
  }
}
