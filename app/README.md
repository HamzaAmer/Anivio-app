# Anivio app (Flutter)

Scaffold milestone 1: theme (AR dark, EN light, switchable), shared glass layer
(`AppGlassLayer`, `liquid_glass_renderer`), and the glass tab bar with the
crimson orb. Content is placeholder gradients. No piracy sources; real data
will come from AniList/Jikan metadata.

- Full glass needs Impeller + Flutter GPU on a real device (iOS first). On web
  and in tests the package falls back to FakeGlass.
- Web preview params for screenshots: `?lang=ar|en&theme=dark|light&tab=0..3`.
- Icons in `assets/icons/` are cropped from Hamzah's icon sheet (about 590 px,
  upscaled to 1024 as placeholders). Fonts (Tajawal, Inter) are not bundled yet.

```
flutter pub get
flutter test
flutter run --enable-flutter-gpu
```
