// The first-run walkthrough runs once per install: the flag it records at the
// end is what the next launch reads, and the shell opens on the tabs when it
// is set.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/screens/new_shell.dart';

import 'fake_auth.dart';
import 'phase3_fakes.dart';

void main() {
  test('a new install has not finished the walkthrough', () async {
    SharedPreferences.setMockInitialValues({});
    await FirstRun.load();
    expect(FirstRun.done, isFalse);
  });

  test('finishing it is remembered across launches', () async {
    SharedPreferences.setMockInitialValues({});
    await FirstRun.load();
    await FirstRun.markDone();
    expect(FirstRun.done, isTrue);

    // A later launch reads the same flag back off the device.
    await FirstRun.load();
    expect(FirstRun.done, isTrue);
  });

  testWidgets('a new install opens on the walkthrough', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await FirstRun.load();
    await tester.pumpWidget(_shell());
    await tester.pump();
    expect(find.text('ابدأ'), findsOneWidget);
  });

  testWidgets('a finished install opens on the tabs', (tester) async {
    SharedPreferences.setMockInitialValues({FirstRun.key: true, 'guest_assistant_name_chosen_v1': true});
    await FirstRun.load();
    await tester.pumpWidget(_shell());
    await tester.pump();
    expect(find.text('ابدأ'), findsNothing);
  });
}

Widget _shell() {
  final works = [fakeMedia(1, 'Seeded Show')];
  catalog.value = CatalogState(
    LoadStatus.ready,
    snapshot: CatalogSnapshot(
      trending: works,
      popular: works,
      source: CatalogSource.anilist,
    ),
  );
  trendingFeed.seed(works, more: false);
  popularFeed.seed(works, more: false);
  topRatedFeed.seed(works, more: false);
  mangaFeed.seed(const [], more: false);
  manhwaFeed.seed(const [], more: false);
  airedFeed.items.value = [AiredEpisode(works.first, 1, DateTime.now())];
  airedFeed.ended.value = true;
  airedFeed.failed.value = false;
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    home: NewShell(
      onToggleLocale: _noop,
      onToggleTheme: _noop,
      browseSource: FakeBrowseSource(),
      arabicSource: FakeArabicSource(),
      commentsSource: FakeCommentsSource()..signedIn = false,
      communitySource: FakeCommunitySource()..signedIn = false,
      importer: FakeImporter(),
      auth: FakeAuthGateway(),
      airedLoader: () async => const [],
    ),
  );
}

void _noop() {}
