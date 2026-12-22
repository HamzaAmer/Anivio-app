import '../models.dart';

/// MOCK LAYER. Everything here is fake and only used when the app is run
/// with --dart-define=USE_MOCK=true, or for user data (library, progress)
/// until Supabase sync exists. It never replaces a failed live request.
const _a = 'https://s4.anilist.co/file/anilistcdn/media/';

class MockData {
  static const hero = Media(
    'Demon Slayer',
    '${_a}anime/banner/101922-33MtJGsUSxga.jpg',
    meta: '8.9  •  2024  •  8/24',
  );

  static const trending = [
    Media('Demon Slayer', '${_a}anime/cover/large/bx101922-WBsBl0ClmgYL.jpg'),
    Media('Solo Leveling', '${_a}anime/cover/large/bx151807-it355ZgzquUd.png'),
    Media('Naruto', '${_a}anime/cover/large/bx20-dE6UHbFFg1A5.jpg'),
    Media('One Piece', '${_a}anime/cover/large/bx21-ELSYx3yMPcKM.jpg'),
  ];

  static const popular = [
    Media(
      'Demon Slayer',
      '${_a}anime/cover/large/bx101922-WBsBl0ClmgYL.jpg',
      meta: '8.9',
    ),
    Media(
      'Solo Leveling',
      '${_a}anime/cover/large/bx151807-it355ZgzquUd.png',
      meta: '8.4',
    ),
    Media(
      'Naruto',
      '${_a}anime/cover/large/bx20-dE6UHbFFg1A5.jpg',
      meta: '8.3',
    ),
    Media(
      'One Piece',
      '${_a}anime/cover/large/bx21-ELSYx3yMPcKM.jpg',
      meta: '8.9',
    ),
    Media(
      'Attack on Titan',
      '${_a}anime/cover/large/bx16498-buvcRTBx4NSm.jpg',
      meta: '8.5',
    ),
    Media(
      'Berserk',
      '${_a}manga/cover/large/bx30002-Cul4OeN7bYtn.jpg',
      meta: '9.4',
    ),
  ];

  static const detail = Detail(
    'Mock synopsis. Not real data.',
    ['Action', 'Fantasy'],
    5,
    links: [WatchLink('Mock', 'https://example.com')],
  );

  // User data: stays mock until accounts and sync exist.
  static const continueWatching = [
    Media(
      'Solo Leveling',
      '${_a}anime/cover/large/bx151807-it355ZgzquUd.png',
      meta: 'Ep 11/12',
      progress: .9,
    ),
    Media(
      'Attack on Titan',
      '${_a}anime/cover/large/bx16498-buvcRTBx4NSm.jpg',
      meta: 'Ep 24/25',
      progress: .95,
    ),
    Media(
      'Naruto',
      '${_a}anime/cover/large/bx20-dE6UHbFFg1A5.jpg',
      meta: 'Ep 120/220',
      progress: .55,
    ),
  ];
  static const continueReading = Media(
    'Berserk',
    '${_a}manga/cover/large/bx30002-Cul4OeN7bYtn.jpg',
    meta: 'Ch 12',
    progress: .33,
  );
  static const library = [
    Media(
      'Solo Leveling',
      '${_a}anime/cover/large/bx151807-it355ZgzquUd.png',
      meta: 'Ep 11/12',
      progress: .9,
    ),
    Media(
      'Attack on Titan',
      '${_a}anime/cover/large/bx16498-buvcRTBx4NSm.jpg',
      meta: 'Ep 24/25',
      progress: .95,
    ),
    Media(
      'Naruto',
      '${_a}anime/cover/large/bx20-dE6UHbFFg1A5.jpg',
      meta: 'Ep 120/220',
      progress: .55,
    ),
    Media(
      'One Piece',
      '${_a}anime/cover/large/bx21-ELSYx3yMPcKM.jpg',
      meta: 'Ep 400/1100',
      progress: .36,
    ),
    Media(
      'Berserk',
      '${_a}manga/cover/large/bx30002-Cul4OeN7bYtn.jpg',
      meta: 'Ch 12',
      progress: .33,
    ),
  ];
}
