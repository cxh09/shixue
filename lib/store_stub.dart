import 'dart:typed_data';

import 'models.dart';

Future<String?> readData() async => null;

String? readDataSync() => null;

Future<void> writeData(String text) async {}

Future<void> clearData() async {}

Future<String?> pickImage(String source) async => null;

Future<List<String>> pickMultiImages() async => const [];

Future<PickedDoc?> pickDocument() async => null;

Future<String?> exportFile(String name, String content) async => null;

Future<String?> importFile() async => null;

Future<bool> downloadImageBytes(String name, Uint8List bytes) async => false;
