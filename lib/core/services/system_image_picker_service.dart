import 'package:image_picker/image_picker.dart';

import 'package:my_home_inventory/core/interfaces/capability_interfaces.dart';

/// Default [ImagePickerService] backed by the `image_picker` plugin.
final class SystemImagePickerService implements ImagePickerService {
  SystemImagePickerService({ImagePicker? picker})
    : _picker = picker ?? ImagePicker();

  final ImagePicker _picker;

  @override
  Future<String?> pickFromCamera() async {
    final XFile? file = await _picker.pickImage(source: ImageSource.camera);
    return file?.path;
  }

  @override
  Future<String?> pickFromGallery() async {
    final XFile? file = await _picker.pickImage(source: ImageSource.gallery);
    return file?.path;
  }
}
