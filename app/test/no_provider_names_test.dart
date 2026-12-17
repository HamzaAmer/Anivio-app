// Source/provider names are hidden from the user everywhere (owner rule,
// 2026-12-17: the AniList attribution sentence in statistics was deleted
// and every other user-facing source/provider name audited out). The only
// exceptions are services the user explicitly connects or installs
// themselves: Anime Cloud / Anime Slayer / Anime Witcher import accounts
// and user-chosen subtitle addons.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:anivio/l10n/strings.dart';

void main() {
  test('reader strings carry no source name', () {
    for (final locale in [const Locale('ar'), const Locale('en')]) {
      final s = Strings(locale);
      expect(s.t('credit'), isEmpty);
      expect(s.t('noChapters'), isNot(contains('MangaDex')));
    }
  });

  test('screens show no hidden source/provider names', () {
    const banned = [
      'AniList',
      'Jikan',
      'MangaDex',
      'MyAnimeList',
      'Supabase',
      'Firebase',
      'Gemini',
      'fareeqx',
      'ManhwaLek',
      'Anime4Up',
      'AnimeLuxe',
      'animeify',
      'MediaFire',
      'Mangainfo',
      'AniSkip',
    ];
    // Files whose names are the user's own connected accounts / addons.
    const allowedFiles = {
      'sync_reference.dart',
      'account_settings_reference.dart',
      'first_run_reference.dart',
      'subtitle_addons_section.dart',
    };
    final screens = Directory('lib/screens');
    for (final entity in screens.listSync()) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final name = entity.uri.pathSegments.last;
      if (allowedFiles.contains(name)) continue;
      for (final line in entity.readAsLinesSync()) {
        final trimmed = line.trimLeft();
        if (trimmed.startsWith('//') || trimmed.startsWith('import ')) {
          continue;
        }
        // Only quoted user-facing literals count, not identifiers.
        for (final match in RegExp(r"'([^']*)'").allMatches(line)) {
          final literal = match.group(1)!;
          for (final word in banned) {
            expect(
              literal,
              isNot(contains(word)),
              reason: '$name shows provider name $word: $literal',
            );
          }
        }
      }
    }
  });
}
