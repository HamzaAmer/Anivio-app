# Anivio — أنيفيو

**بيتك العربي للأنمي والمانجا والمانهوا.**

أنيفيو تطبيق حر ومفتوح المصدر، وُلد من حب الأنمي وصُنع ليكون رفيقك اليومي: شاهد حلقاتك بترجمة عربية، واقرأ فصولك المفضلة، وتابع تقدمك حلقةً بحلقة وفصلاً بفصل، كل ذلك في واجهة عربية أنيقة سريعة صُممت بعناية لتليق بما تحب.

لا جدران مدفوعة، ولا ميزات مقفلة: المشاهدة والقراءة ومكتبتك وميا — مساعدتك الذكية التي ترشّح لك حسب ذوقك وتحميك من الحرق — كلها مجانية للجميع، اليوم وغداً ودائماً.

## التحميل

**[⬇️ حمّل أحدث إصدار (Android + iOS)](https://github.com/HamzaAmer/Anivio-app/releases/latest)**

- **أندرويد:** نزّل `Anivio.apk` وثبّته.
- **آيفون:** نزّل `Anivio.ipa` (غير موقعة، تحتاج توقيعاً جانبياً بـ AltStore أو SideStore).

## لقطات من التطبيق

<p align="center">
  <img src="docs/screenshots/home.svg" alt="الرئيسية" width="32%">
  <img src="docs/screenshots/details.svg" alt="صفحة العمل" width="32%">
  <img src="docs/screenshots/season.svg" alt="الموسم" width="32%">
</p>
<p align="center">
  <img src="docs/screenshots/library.svg" alt="مكتبتي" width="32%">
  <img src="docs/screenshots/community.svg" alt="المجتمع" width="32%">
  <img src="docs/screenshots/episode.svg" alt="الحلقة والتعليقات" width="32%">
</p>
<p align="center">
  <img src="docs/screenshots/player.svg" alt="المشغّل" width="98%">
</p>

## المزايا

- **مشاهدة بترجمة عربية** مع جودات حقيقية ومشغّل مصمم بعناية، وإضافات ترجمة تختارها بنفسك.
- **قراءة مانجا ومانهوا** بفصول عربية وقارئ سلس.
- **ميا** — مساعدة متخصصة في الأنمي والمانجا والتطبيق، ترشّح حسب ذوقك وتحميك من الحرق حسب تقدمك الفعلي.
- **مكتبة وتقدم** يزامنان عبر أجهزتك، مع استيراد من حساباتك الأخرى.
- **مجتمع وغرف مشاهدة جماعية** مع أصدقائك.
- **واجهة عربية أولاً** بخط ثمانية، ومظهر داكن وفاتح وزجاج سائل اختياري.

## البناء

```bash
python3 tool/decode_assets.py   # الأصول الثنائية مخزنة base64 نصياً
cd app && flutter pub get
flutter build apk --release     # أندرويد
flutter build ios --release --no-codesign  # آيفون (IPA غير موقعة)
```

الإعدادات تمرر وقت البناء فقط، بلا أي مفاتيح في الكود — انظر `.env.example`.
الخادم الخلفي خاص وغير مشمول في هذا المستودع؛ وجّه التطبيق لخادمك بـ `ANIVIO_BACKEND_URL`.

## المساهمة

البلاغات والمساهمات مرحب بها. افتح Issue قبل التغييرات الكبيرة.

## الرخصة

GPL-3.0 — انظر [LICENSE](LICENSE). صُنع بكل حب من حمزة.

---

# Anivio (English)

**Your Arabic home for anime, manga, and manhwa.**

Anivio is a free, open-source, Arabic-first Flutter app: watch episodes with Arabic subtitles, read Arabic manga/manhwa chapters, track your progress, and chat with Mia — a specialized assistant that recommends by your taste and protects you from spoilers based on your real progress. No paywalls, no locked features.

Build: decode the base64-stored binary assets (`python3 tool/decode_assets.py`), then `flutter build apk --release` or `flutter build ios --release --no-codesign`. All configuration is build-time only (see `.env.example`); no keys live in the code. The backend is private and not included — point the app at your own with `ANIVIO_BACKEND_URL`.

Licensed under GPL-3.0. Made with love by Hamza.
