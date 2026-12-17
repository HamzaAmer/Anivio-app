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
    thmanyahSans800Base64,
    thmanyahSans900Base64,
  ]) {
    final bytes = base64Decode(data);
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}
