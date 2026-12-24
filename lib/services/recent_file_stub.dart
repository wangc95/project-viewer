import 'dart:typed_data';

Future<Uint8List> readRecentFile(String path) =>
    Future.error(UnsupportedError('Reopening local files is not supported.'));

Future<int> localFileLength(String path) =>
    Future.error(UnsupportedError('Inspecting local files is not supported.'));

Future<String> localFileSha256(String path) =>
    Future.error(UnsupportedError('Hashing local files is not supported.'));
