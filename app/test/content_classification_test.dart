// Content classification regression tests from the 2026-12-24
// 46-work verification sample (live AniList tag ranks). The old
// sets named tags that do not exist in AniList's taxonomy
// (Violence, Profanity, Alcohol, Ecchi, Harem, Tragedy-as-scary)
// and let proxies (Crime, Gambling, Gangs) speak as proof.
import 'package:anivio/data/content_classification.dart';
import 'package:anivio/data/models.dart' show ContentTag;
import 'package:flutter_test/flutter_test.dart';

List<String> verdicts({
  List<String> genres = const [],
  Map<String, int> tags = const {},
  bool isAdult = false,
}) {
  final rows = contentClassification(
    genres: genres,
    tags: [for (final e in tags.entries) ContentTag(e.key, e.value)],
    isAdult: isAdult,
  );
  return [for (final r in rows) r.verdict(richTags: tags.length >= 8)];
}

// Rich filler so absence reads «لا يظهر» where that is honest.
const _rich = {
  'Shounen': 80,
  'Male Protagonist': 80,
  'Ensemble Cast': 79,
  'Travel': 70,
  'Philosophy': 70,
  'Coming of Age': 70,
  'Super Power': 70,
  'Found Family': 70,
};

void main() {
  test('FMAB: violence clear, no invented profanity/drugs verdict', () {
    expect(
      verdicts(
        genres: ['Action', 'Adventure', 'Drama', 'Fantasy'],
        tags: {
          ..._rich,
          'Military': 92,
          'War': 90,
          'Tragedy': 89,
          'Gore': 60,
          'Human Experimentation': 60,
        },
      ),
      ['لا يظهر', 'واضح', 'غير معروف', 'غير معروف', 'واضح'],
    );
  });

  test('Spy x Family: Crime is not drugs, assassins cap at mild', () {
    expect(
      verdicts(
        genres: ['Action', 'Comedy', 'Slice of Life', 'Supernatural'],
        tags: {..._rich, 'Espionage': 95, 'Assassins': 80, 'Crime': 77},
      ),
      ['لا يظهر', 'خفيف', 'غير معروف', 'غير معروف', 'لا يظهر'],
    );
  });

  test('Kakegurui: Gambling is not a substance', () {
    expect(
      verdicts(
        genres: ['Drama', 'Mystery', 'Psychological'],
        tags: {
          ..._rich,
          'Gambling': 99,
          'Body Horror': 65,
          'Bullying': 60,
          'Death Game': 47,
        },
      ),
      ['لا يظهر', 'خفيف', 'غير معروف', 'غير معروف', 'واضح'],
    );
  });

  test('Clannad After Story: Gangs/Tragedy do not make it foul/scary', () {
    expect(
      verdicts(
        genres: ['Drama', 'Romance', 'Slice of Life', 'Supernatural'],
        tags: {..._rich, 'Tragedy': 93, 'Gangs': 79, 'Family Life': 98},
      ),
      ['لا يظهر', 'خفيف', 'خفيف', 'غير معروف', 'لا يظهر'],
    );
  });

  test('Your Lie in April: tragedy alone is not scary', () {
    expect(
      verdicts(
        genres: ['Drama', 'Music', 'Romance', 'Slice of Life'],
        tags: {..._rich, 'Tragedy': 92, 'Classical Music': 93},
      ),
      ['لا يظهر', 'لا يظهر', 'غير معروف', 'غير معروف', 'لا يظهر'],
    );
  });

  test('Grand Blue: Bar setting gives mild alcohol, nudity clear', () {
    expect(
      verdicts(
        genres: ['Comedy', 'Slice of Life', 'Sports'],
        tags: {..._rich, 'Nudity': 86, 'Bar': 42, 'College': 83},
      ),
      ['واضح', 'لا يظهر', 'غير معروف', 'خفيف', 'لا يظهر'],
    );
  });

  test('Frieren: Demons give mild violence, not all-clean', () {
    expect(
      verdicts(
        genres: ['Adventure', 'Drama', 'Fantasy'],
        tags: {..._rich, 'Demons': 71, 'Magic': 95, 'Elf': 91},
      ),
      ['لا يظهر', 'خفيف', 'غير معروف', 'غير معروف', 'خفيف'],
    );
  });

  test('Tawawa: Ecchi genre is indecent evidence despite low Nudity', () {
    expect(
      verdicts(
        genres: ['Ecchi', 'Slice of Life'],
        tags: {..._rich, 'Nudity': 22, 'Office Lady': 86},
      ),
      ['واضح', 'لا يظهر', 'غير معروف', 'غير معروف', 'لا يظهر'],
    );
  });

  test('Hajime no Ippo: boxing sport is mild violence, not gore', () {
    expect(
      verdicts(
        genres: ['Comedy', 'Drama', 'Sports'],
        tags: {..._rich, 'Boxing': 98, 'Martial Arts': 83, 'Bullying': 47},
      ),
      ['لا يظهر', 'خفيف', 'غير معروف', 'غير معروف', 'خفيف'],
    );
  });

  test('Berserk manga: rape/gore/body horror all clear', () {
    expect(
      verdicts(
        genres: ['Action', 'Adventure', 'Drama', 'Fantasy', 'Horror'],
        tags: {
          ..._rich,
          'Rape': 82,
          'Gore': 88,
          'Body Horror': 80,
          'Tragedy': 97,
          'Cosmic Horror': 90,
        },
      ),
      ['واضح', 'واضح', 'غير معروف', 'غير معروف', 'واضح'],
    );
  });

  test('sparse tags stay unknown instead of a clean bill', () {
    expect(
      verdicts(
        genres: ['Comedy', 'Fantasy'],
        tags: {'Chibi': 79, 'Parody': 79, 'Military': 50, 'Shounen': 20},
      ),
      ['غير معروف', 'خفيف', 'غير معروف', 'غير معروف', 'غير معروف'],
    );
  });

  test('adult work is indecent-clear', () {
    expect(verdicts(isAdult: true).first, 'واضح');
  });
}
