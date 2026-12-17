// lib/theme/anivio_player_tokens.dart
// flutter 3.x. مصدر القيم: docs/design/extra/player-preview.html فقط.
// التحويل: alpha = round(a * 255). ممنوع استخدام أي لون أو شفافية من خارج هذا الملف في شاشة المشغّل.
import 'package:flutter/painting.dart';

abstract final class AnivioPlayerTokens {
  // زر الحلقات: rgba(16,16,19,.50) / rgba(255,255,255,.22)
  static const episodesBg = Color(0x80101013);
  static const episodesBorder = Color(0x38FFFFFF);

  // قوائم الحلقات والإعدادات والترجمة والتتبّع: rgba(24,24,30,.94) / rgba(0,0,0,.60)
  static const sheetBg = Color(0xF018181E);
  static const sheetScrim = Color(0x99000000);

  // لوحة المشاهدة مع الأصحاب: #101014 / rgba(255,255,255,.09)
  static const partyBg = Color(0xFF101014);
  static const partyBorder = Color(0x17FFFFFF);

  // القفل: rgba(16,16,19,.78) / rgba(255,255,255,.18)
  static const lockBg = Color(0xC7101013);
  static const lockBorder = Color(0x2EFFFFFF);

  // السطوع والصوت: rgba(16,16,19,.82) / rgba(255,255,255,.22)
  static const brightnessBg = Color(0xD1101013);
  static const brightnessBorder = Color(0x38FFFFFF);

  // النقر المزدوج: rgba(16,16,19,.72) / rgba(255,255,255,.14)
  static const doubleTapBg = Color(0xB8101013);
  static const doubleTapBorder = Color(0x24FFFFFF);

  // تخطي المقدمة: rgba(16,16,19,.78) / rgba(251,113,133,.55)
  static const skipIntroBg = Color(0xC7101013);
  static const skipIntroBorder = Color(0x8CFB7185);

  // الحلقة التالية (مسار حلقة العدّاد): #2C2C34
  static const nextRing = Color(0xFF2C2C34);

  // FILL: خلفية المشهد، تظليل الفيديو، بطاقة أكمل من حيث توقفت، زر المشاهدة مع الأصحاب،
  // ألوان النص والوقت والأيقونات، شفافية شريط التقدم والتحميل.
  // غير موجودة في الكشف. تُسحب من player-preview.html: grep -n "rgba\|#" docs/design/extra/player-preview.html
}
