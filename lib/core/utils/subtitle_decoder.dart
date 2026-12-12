import 'package:mimori/core/logging/diagnostic_logger.dart';

import 'dart:typed_data' show Endian;
import 'dart:convert';

import 'package:flutter/services.dart';

class SubtitleDecoder {
  static const channel = MethodChannel('com.moakiee.mimori/subtitles');
  static Future<Map<String, String>> candidates(List<int> bytes) async {
    if (bytes.length > 2097152) throw const FormatException('2 MB');
    final data = Uint8List.fromList(bytes);
    final view = ByteData.sublistView(data);
    if (bytes.length >= 2 && [0xfffe, 0xfeff].contains(view.getUint16(0))) {
      if (bytes.length.isOdd) throw const FormatException('UTF-16');
      final endian = bytes.first == 255 ? Endian.little : Endian.big;
      final text = String.fromCharCodes([
        for (int i = 2; i < data.length; i += 2) view.getUint16(i, endian),
      ]);
      if (text.runes.any((r) => r >= 0xd800 && r <= 0xdfff)) {
        throw const FormatException('UTF-16');
      }
      return {'UTF-16': text};
    }
    try {
      final text = utf8.decode(data);
      if (text.contains('\x00')) throw const FormatException();
      return {'UTF-8': text};
    } on FormatException {
      if (data.contains(0) ||
          data.length >= 3 &&
              data[0] == 239 &&
              data[1] == 187 &&
              data[2] == 191) {
        rethrow;
      }
      DiagnosticLogger.instance.log(DiagnosticEvent.subtitleEncoding);
      final options = await channel.invokeMapMethod<String, String>(
        'decode',
        data,
      );
      if (options == null || options.isEmpty) {
        throw const FormatException('Invalid subtitle encoding');
      }
      return options;
    }
  }

  static String preferred(Map<String, String> options) {
    for (final text in options.values) {
      if (RegExp('[ぁ-んァ-ヶ]').hasMatch(text)) return text;
    }
    return options['GB18030'] ?? options['GBK'] ?? options.values.first;
  }
}
