import '../api/api_client.dart';

class NewsItem {
  const NewsItem(
    this.title,
    this.url,
    this.date,
    this.source,
    this.excerpt,
    this.about,
  );
  final String title;
  final String url;
  final DateTime date;
  final String source;
  final String excerpt;
  final String about; // the anime this item is about
}

/// News from MyAnimeList's own news pages through the Jikan public API.
/// Items link out to the publisher; nothing is copied beyond title and a short excerpt.
class NewsRepository {
  NewsRepository(this._api);
  final ApiClient _api;
  static const _base = 'https://api.jikan.moe/v4';

  Future<List<NewsItem>> latest({int titles = 6, int perTitle = 2}) async {
    final now = await _api.getJson('$_base/seasons/now?limit=$titles&sfw=true');
    final shows = (now['data'] as List).take(titles).toList();
    final out = <NewsItem>[];
    var failures = 0;
    // Requests start 400 ms apart (Jikan rate limit) but do not wait for each other,
    // so a slow or blocked connection costs one timeout, not six.
    final parts = await Future.wait([
      for (var i = 0; i < shows.length; i++)
        Future<List<NewsItem>?>.delayed(
          Duration(milliseconds: 400 * i),
          () async {
            final s = shows[i];
            try {
              final j = await _api.getJson('$_base/anime/${s['mal_id']}/news');
              final items = <NewsItem>[];
              for (final n in (j['data'] as List).take(perTitle)) {
                final d = DateTime.tryParse((n['date'] ?? '') as String);
                final url = (n['url'] ?? '') as String;
                if (d == null || url.isEmpty) continue;
                items.add(
                  NewsItem(
                    (n['title'] ?? '') as String,
                    url,
                    d,
                    '',
                    ((n['excerpt'] ?? '') as String).trim(),
                    (s['title_english'] ?? s['title'] ?? '') as String,
                  ),
                );
              }
              return items;
            } on ApiException {
              return null;
            }
          },
        ),
    ]);
    for (final p in parts) {
      if (p == null) {
        failures++;
      } else {
        out.addAll(p);
      }
    }
    if (out.isEmpty && failures > 0) throw ApiException('News unavailable');
    out.sort((a, b) => b.date.compareTo(a.date));
    return out;
  }
}
