import 'dart:convert';
import 'dart:typed_data';

// Only the two reviewed catalog fonts are binary template assets. Adding a
// different filename or font requires an explicit source/policy review.
const flutterFontLicenses = <String, String>{
  'assets/fonts/Roboto-Regular.ttf': 'assets/fonts/Roboto-LICENSE.txt',
  'assets/fonts/NotoNaskhArabic-Regular.ttf':
      'assets/fonts/NotoNaskhArabic-LICENSE.txt',
};
const flutterFontNotice = 'assets/fonts/NOTICE.md';
const maxFlutterFontBytes = 1048576;

Uint8List decodeEmbeddedFlutterFont(String path, String encoded) {
  if (!flutterFontLicenses.containsKey(path) ||
      encoded.length > ((maxFlutterFontBytes + 2) ~/ 3) * 4) {
    throw const FormatException('Unsupported or oversized embedded font.');
  }
  final bytes = base64Decode(encoded);
  if (bytes.length < 12 || bytes.length > maxFlutterFontBytes) {
    throw const FormatException('Invalid embedded font size.');
  }
  final trueType =
      bytes[0] == 0 && bytes[1] == 1 && bytes[2] == 0 && bytes[3] == 0;
  final openType =
      bytes[0] == 0x4f &&
      bytes[1] == 0x54 &&
      bytes[2] == 0x54 &&
      bytes[3] == 0x4f;
  if (!trueType && !openType) {
    throw const FormatException('Invalid embedded font header.');
  }
  return bytes;
}
