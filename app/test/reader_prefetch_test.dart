// Reader page-prefetch window: current page first, then lookahead in
// reading order, then lookbehind — clamped at both chapter ends.
import 'package:anivio/screens/reader_reference.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('readerPrefetchIndices', () {
    test('opens on page 1: current first, then 4 ahead, none behind', () {
      expect(readerPrefetchIndices(0, 17), [0, 1, 2, 3, 4]);
    });

    test('mid-chapter: current, 4 ahead in order, 1 behind last', () {
      expect(readerPrefetchIndices(8, 17), [8, 9, 10, 11, 12, 7]);
    });

    test('near the end: ahead clamps to the last page', () {
      expect(readerPrefetchIndices(15, 17), [15, 16, 14]);
      expect(readerPrefetchIndices(16, 17), [16, 15]);
    });

    test('second page: one behind, full lookahead', () {
      expect(readerPrefetchIndices(1, 17), [1, 2, 3, 4, 5, 0]);
    });

    test('short chapters never index out of range', () {
      expect(readerPrefetchIndices(0, 1), [0]);
      expect(readerPrefetchIndices(0, 2), [0, 1]);
      expect(readerPrefetchIndices(1, 2), [1, 0]);
      expect(readerPrefetchIndices(2, 3), [2, 1]);
    });

    test('empty chapter prefetches nothing', () {
      expect(readerPrefetchIndices(0, 0), isEmpty);
      expect(readerPrefetchIndices(3, 0), isEmpty);
    });

    test('out-of-range current is clamped', () {
      expect(readerPrefetchIndices(-5, 17), [0, 1, 2, 3, 4]);
      expect(readerPrefetchIndices(99, 17), [16, 15]);
    });

    test('custom ahead/behind window sizes', () {
      expect(readerPrefetchIndices(5, 20, ahead: 2, behind: 2), [
        5,
        6,
        7,
        4,
        3,
      ]);
      expect(readerPrefetchIndices(5, 20, ahead: 0, behind: 0), [5]);
    });

    test('no duplicates and all indices in range for every position', () {
      for (var count = 1; count <= 30; count++) {
        for (var current = 0; current < count; current++) {
          final idx = readerPrefetchIndices(current, count);
          expect(
            idx.toSet().length,
            idx.length,
            reason: 'duplicates at current=$current count=$count',
          );
          expect(idx.first, current);
          expect(
            idx.every((i) => i >= 0 && i < count),
            isTrue,
            reason: 'out of range at current=$current count=$count',
          );
        }
      }
    });
  });
}
