import 'dart:typed_data';

import 'models.dart';

Future<String?> readData() async => null;

String? readDataSync() => null;

Future<void> writeData(String text) async {}

Future<void> clearData() async {}

Future<String?> readKeyStore() async => null;

Future<void> writeKeyStore(String key) async {}

Future<void> clearKeyStore() async {}

Future<String?> saveDocPreview(String name, Uint8List bytes) async => null;

Future<bool> docPreviewExists(String path) async => false;

Future<String?> pickImage(String source) async => null;

Future<List<String>> pickMultiImages() async => const [];

Future<PickedDoc?> pickDocument() async => null;

Future<String?> exportFile(String name, Uint8List bytes) async => null;

Future<Uint8List?> importFile() async => null;

Future<bool> downloadImageBytes(String name, Uint8List bytes) async => false;

Future<String?> writeAutoBackup(String name, String content) async => null;

Future<List<String>> listAutoBackups() async => const [];

Future<String?> readAutoBackup(String path) async => null;

Future<void> deleteAutoBackup(String path) async {}

Future<String?> pickQrImage() async => null;
