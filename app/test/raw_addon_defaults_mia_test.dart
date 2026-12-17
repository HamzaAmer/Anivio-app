import 'package:anivio/data/app_state.dart' show themeModeN;
import 'package:anivio/data/mia_conversation_store.dart';
import 'package:anivio/data/mia_repository.dart';
import 'package:anivio/data/nav_colour.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:anivio/data/title_match.dart';
import 'package:anivio/glass/app_glass.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('new install defaults: dark, glass off, black bar', () async {
    SharedPreferences.setMockInitialValues({});
    themeModeN.value = ThemeMode.light;
    liquidGlassN.value = true;
    navColourN.value = NavColour.crimson;
    await Prefs.load();
    await LiquidGlassSetting.load();
    await NavColourSetting.load();
    expect(themeModeN.value, ThemeMode.dark);
    expect(liquidGlassN.value, isFalse);
    expect(navColourN.value, NavColour.black);
  });

  test('saved appearance choices still win', () async {
    SharedPreferences.setMockInitialValues({
      'theme': 'light',
      'liquid_glass': true,
      'nav_colour': 'crimson',
    });
    await Prefs.load();
    await LiquidGlassSetting.load();
    await NavColourSetting.load();
    expect(themeModeN.value, ThemeMode.light);
    expect(liquidGlassN.value, isTrue);
    expect(navColourN.value, NavColour.crimson);
  });

  test('Dark Summoner head query + raw classification', () {
    expect(
      searchQueriesFor(["I'm Dating a Dark Summoner"]),
      contains('Dark Summoner'),
    );
    final hits = matchTitleHits([
      {
        'provider': 'animesdk_anikoto',
        'id': 'anikoto:9055',
        'title': "I'm Dating a Dark Summoner",
        'arabic': false,
        'raw': true,
      },
      {
        'provider': 'consumet_gogo',
        'id': 'gogo:1',
        'title': "I'm Dating a Dark Summoner",
        'arabic': false,
        'raw': false,
      },
    ], ["I'm Dating a Dark Summoner"]);
    expect(hits.first.raw, isTrue);
    expect(hits.last.raw, isFalse);
  });

  test('raw stream is addon-eligible, hardsub/unknown are not', () {
    const raw = PlayableStream(
      url: 'https://x/v.m3u8',
      audio: AudioKind.sub,
      rawVideo: true,
    );
    const hard = PlayableStream(
      url: 'https://x/v.mp4',
      audio: AudioKind.sub,
      hardsub: true,
    );
    expect(raw.isAddonEligible, isTrue);
    expect(raw.isArabic, isFalse);
    expect(hard.isAddonEligible, isFalse);
  });

  test('Mia Arabic title request and tbate are search, not story', () {
    expect(miaIntentFor('نبي مانهوا البداية بعد النهاية'), 'search');
    expect(miaIntentFor('tbate'), 'search');
    expect(miaIntentFor('نبي tbate'), 'search');
    expect(miaIntentFor('شن صار في البداية بعد النهاية؟'), 'story');
  });

  test('Mia conversations persist locally and delete instantly', () async {
    SharedPreferences.setMockInitialValues({});
    final store = MiaConversationStore(SupabaseClient(persist: false));
    await store.save(
      MiaStoredConversation(
        id: 'conv-1',
        updatedAt: DateTime(2026, 12, 16),
        messages: const [
          MiaStoredMessage(text: 'نبي مانهوا البداية بعد النهاية', mine: true),
          MiaStoredMessage(
            text: 'لقيت لك النتائج هذه',
            reply: MiaReply(
              conversationId: 'conv-1',
              text: 'لقيت لك النتائج هذه',
              cards: [
                MiaCard(
                  workId: '1',
                  medium: 'manhwa',
                  titleEn: 'The Beginning After the End',
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final loaded = await store.load();
    expect(loaded, hasLength(1));
    expect(loaded.single.messages.last.reply?.cards.single.titleEn,
        'The Beginning After the End');
    await store.delete('conv-1');
    expect(await store.load(), isEmpty);
  });
}
