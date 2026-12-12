import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:monitor_core/monitor_core.dart';

/// The user's own reference pictures live with this install's local state.
/// Inventory records remain in ModelStore and do not carry image bytes.
class InventoryPhotos {
  const InventoryPhotos(this.stateDir);
  final String stateDir;
  static const maxBytes = 12 * 1024 * 1024;

  File file(String id) {
    if (!validModelId(id)) throw ArgumentError.value(id, 'item id');
    return File('$stateDir/inventory-photos/$id.image');
  }

  bool has(String id) {
    try {
      final size = file(id).lengthSync();
      return size > 0 && size <= maxBytes;
    } on FileSystemException {
      return false;
    }
  }

  Future<bool> select(String id) async {
    const formats = XTypeGroup(
      label: 'Equipment photos',
      extensions: ['jpg', 'jpeg', 'png', 'webp'],
      mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
    );
    final image = await openFile(acceptedTypeGroups: [formats]);
    if (image == null) return false;
    if (await image.length() > maxBytes) {
      throw const FormatException('Choose a photo under 12 MB.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in image.openRead(0, maxBytes + 1)) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) {
        throw const FormatException('Choose a photo under 12 MB.');
      }
    }
    await save(id, bytes.takeBytes());
    return true;
  }

  Future<void> save(String id, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('Choose a photo under 12 MB.');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width * descriptor.height > 24000000) {
          throw const FormatException('Choose a photo under 24 megapixels.');
        }
      } finally {
        descriptor.dispose();
      }
    } on FormatException {
      rethrow;
    } on Exception {
      throw const FormatException('That file could not be read as a photo.');
    } finally {
      buffer.dispose();
    }
    final output = file(id);
    await output.parent.create(recursive: true);
    final staging = await output.parent.createTemp('.inventory-');
    try {
      final temp = File('${staging.path}/photo');
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(output.path);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }
}
