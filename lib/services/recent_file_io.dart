import 'dart:io';
import 'dart:typed_data';

Future<Uint8List> readRecentFile(String path) => File(path).readAsBytes();
