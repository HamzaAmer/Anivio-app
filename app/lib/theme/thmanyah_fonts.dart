import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show FontLoader;

import 'thmanyah_font_data.dart';

/// The Arabic face. Inter stays the Latin face (English titles, numbers).
const String thmanyahSansFamily = 'ThmanyahSans';

bool _loaded = false;

/// Registers Thmanyah Sans (weights 400/500/700/900, plus the 700 face
/// relabelled as 800 so the design's weight-800 lines render 700 — the
/// family has no real 800) from the embedded base64 OTF data.
///
/// The font cannot ship as binary assets: the repo push route is
/// UTF-8-only. Embedding in the compiled app is allowed by the
/// font.thmanyah.com licence (free personal + commercial, no standalone
/// redistribution). Call once before runApp; safe to call again.
Future<void> loadThmanyahSans() async {
  if (_loaded) return;
  _loaded = true;
  final loader = FontLoader(thmanyahSansFamily);
  for (final data in const [
    thmanyahSans400Base64,
    thmanyahSans500Base64,
    thmanyahSans700Base64,
    thmanyahSans900Base64,
  ]) {
    final bytes = base64Decode(data);
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  // The 800 face is the 700 outlines with the OS/2 weight class
  // relabelled at runtime — no duplicate copy ships in the binary.
  final relabelled = relabelFontWeight(
    base64Decode(thmanyahSans700Base64),
    800,
  );
  loader.addFont(Future.value(ByteData.view(relabelled.buffer)));
  await loader.load();
}

/// A copy of the OTF in [bytes] whose OS/2 `usWeightClass` reads
/// [weight], with the OS/2 table checksum and the head
/// `checkSumAdjustment` recomputed so the font stays well-formed.
/// Returns the input unchanged if it is not a parseable sfnt.
Uint8List relabelFontWeight(Uint8List bytes, int weight) {
  if (bytes.length < 12) return bytes;
  final out = Uint8List.fromList(bytes);
  final view = ByteData.view(out.buffer);
  final numTables = view.getUint16(4);
  int? os2Offset, os2Length, headOffset;
  var os2Record = -1;
  for (var i = 0; i < numTables; i++) {
    final record = 12 + i * 16;
    if (record + 16 > out.length) return bytes;
    final tag = String.fromCharCodes(out.sublist(record, record + 4));
    final offset = view.getUint32(record + 8);
    final length = view.getUint32(record + 12);
    if (tag == 'OS/2') {
      os2Offset = offset;
      os2Length = length;
      os2Record = record;
    } else if (tag == 'head') {
      headOffset = offset;
    }
  }
  if (os2Offset == null || os2Length == null || os2Length < 6) return bytes;
  view.setUint16(os2Offset + 4, weight);
  view.setUint32(os2Record + 4, _tableChecksum(out, os2Offset, os2Length));
  if (headOffset != null && headOffset + 12 <= out.length) {
    // checkSumAdjustment is computed with the field itself zeroed.
    view.setUint32(headOffset + 8, 0);
    final total = _tableChecksum(out, 0, out.length);
    view.setUint32(headOffset + 8, (0xB1B0AFBA - total) & 0xFFFFFFFF);
  }
  return out;
}

/// sfnt table checksum: sum of big-endian uint32s, zero-padded.
int _tableChecksum(Uint8List bytes, int offset, int length) {
  var sum = 0;
  final end = offset + length;
  for (var i = offset; i < end; i += 4) {
    var word = 0;
    for (var k = 0; k < 4; k++) {
      word = (word << 8) | (i + k < end ? bytes[i + k] : 0);
    }
    sum = (sum + word) & 0xFFFFFFFF;
  }
  return sum;
}
