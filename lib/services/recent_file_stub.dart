import 'dart:typed_data';

Future<Uint8List> readRecentFile(String path) =>
    Future.error(UnsupportedError('Reopening local files is not supported.'));
