/// When an episode/chapter counts as completed (watched/read).
///
/// Opening a unit only *starts* it: it moves the resume pointer and
/// the library status, but it must never mark the unit — or any unit
/// after it — as watched/read. A unit is marked only once the user
/// actually reaches [episodeCompletionThreshold] of it (the credits
/// zone for anime), or the equivalent point of a chapter. Exactly
/// that one unit is marked; following units stay unmarked until they
/// are completed themselves.
library;

/// Fraction of an episode that must play before it is marked watched.
const double episodeCompletionThreshold = 0.90;

/// Fraction of a chapter that must be read before it is marked read.
/// Applies to manga and manhwa alike (same reader, vertical or paged).
const double chapterCompletionThreshold = 0.90;

/// True when playback has reached the completion threshold.
/// Unknown/zero duration never completes: a half-watched episode
/// (e.g. 50%) stays unmarked.
bool episodeReachedCompletion({
  required Duration position,
  required Duration duration,
}) {
  if (duration <= Duration.zero || position <= Duration.zero) return false;
  return position.inMilliseconds >=
      duration.inMilliseconds * episodeCompletionThreshold;
}

/// True when reading has reached the completion threshold, by page
/// (paged mode / page derived from scroll) or by raw scroll fraction
/// (vertical manhwa strips, where pages are tall slices). Reaching
/// the last page is 1.0; opening at page 1 of many is not completion.
bool chapterReachedCompletion({
  required int page,
  required int pageCount,
  double? scrollFraction,
}) {
  var fraction = 0.0;
  if (pageCount > 0 && page > 0) {
    fraction = page / pageCount;
  }
  if (scrollFraction != null && !scrollFraction.isNaN) {
    final s = scrollFraction.clamp(0.0, 1.0);
    if (s > fraction) fraction = s;
  }
  return fraction >= chapterCompletionThreshold;
}
