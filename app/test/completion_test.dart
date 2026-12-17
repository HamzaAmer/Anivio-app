import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/my_list.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    lastEpisode.value = {};
  });

  tearDown(() async {
    await myList.remove(101);
    await myList.remove(102);
    await myList.remove(103);
    lastEpisode.value = {};
  });

  test('finishing the last episode marks the anime completed', () async {
    const m = Media('Naruto', '', id: 101);
    await markAnimeCompleted(m, lastEpisodeNumber: 220);
    expect(myList.of(101)?.status, 'completed');
    expect(lastEpisode.value[101], 220);
  });

  test('finishing promotes watching, never an explicit dropped status', () async {
    await myList.set(const ListEntry(id: 102, manga: false, title: 'X', cover: '', status: 'watching'));
    await markAnimeCompleted(const Media('X', '', id: 102), lastEpisodeNumber: 12);
    expect(myList.of(102)?.status, 'completed');

    await myList.set(const ListEntry(id: 103, manga: false, title: 'Y', cover: '', status: 'dropped'));
    await markAnimeCompleted(const Media('Y', '', id: 103), lastEpisodeNumber: 12);
    expect(myList.of(103)?.status, 'dropped');
  });
}
