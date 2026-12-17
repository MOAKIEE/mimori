import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimori/core/api/api_client.dart';
import 'package:mimori/core/models/common.dart';
import 'package:mimori/core/storage/app_prefs.dart';
import 'package:mimori/screens/search_screen.dart';
import 'package:mimori/screens/tag_browse_screen.dart';
import 'package:mimori/state/auth_state.dart';
import 'package:mimori/state/library_state.dart';
import 'package:mimori/state/player_state.dart';
import 'package:mimori/state/settings_state.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' show TestAdapter, jsonResponse;
import 'download_state_test.dart' show DownloadLibrary;
import 'player_state_test.dart' show TestAudio;

class _TagLibrary extends DownloadLibrary {
  @override
  bool isFavorite(int workId) => false;

  @override
  Set<int> get downloadedWorkIds => const {};

  @override
  Future<List<Map<String, Object?>>> facets() async => const [];
}

class _TagHarness {
  _TagHarness._(this.settings, this.auth, this.library, this.player);

  final SettingsState settings;
  final AuthState auth;
  final _TagLibrary library;
  final PlayerState player;

  static Future<_TagHarness> create({
    Map<String, Object> prefsValues = const {},
  }) async {
    SharedPreferences.setMockInitialValues({
      'ui.useCoverAccent': false,
      ...prefsValues,
    });
    final prefs = await AppPrefs.load();
    final settings = SettingsState(prefs);
    final auth = AuthState(prefs);
    final library = _TagLibrary();
    final player = PlayerState(
      settings: settings,
      library: library,
      audioPlayer: TestAudio(),
    );
    return _TagHarness._(settings, auth, library, player);
  }

  Widget wrap(Widget home) => MultiProvider(
    providers: [
      ChangeNotifierProvider<SettingsState>.value(value: settings),
      ChangeNotifierProvider<AuthState>.value(value: auth),
      ChangeNotifierProvider<LibraryState>.value(value: library),
      ChangeNotifierProvider<PlayerState>.value(value: player),
    ],
    child: MaterialApp(home: home),
  );

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    player.dispose();
    library.dispose();
    auth.dispose();
    settings.dispose();
  }
}

Map<String, Object> _worksJson(List<Map<String, Object>> works) => {
  'works': works,
  'pagination': {'currentPage': 1, 'pageSize': 24, 'totalCount': works.length},
};

void main() {
  testWidgets(
    'TagBrowseScreen loads single tag endpoint, combines multiple tags, and reacts to showNsfw changes',
    (tester) async {
      final harness = await _TagHarness.create();
      final adapter = TestAdapter((request) {
        final decodedPath = Uri.decodeComponent(request.uri.path);
        if (request.uri.path == '/api/tags/500/works') {
          return jsonResponse(
            _worksJson([
              {'id': 10, 'title': 'Ear Licking Only'},
            ]),
          );
        }
        if (decodedPath == r'/api/search/$tag:舔耳$ $-age:adult$') {
          return jsonResponse(
            _worksJson([
              {'id': 11, 'title': 'SFW Ear Licking'},
            ]),
          );
        }
        if (decodedPath.startsWith('/api/search/') &&
            decodedPath.contains(r'$tag:舔耳$') &&
            decodedPath.contains(r'$tag:ASMR$') &&
            decodedPath.contains(r'$-age:adult$')) {
          return jsonResponse(
            _worksJson([
              {'id': 12, 'title': 'SFW ASMR Ear Licking'},
            ]),
          );
        }
        return jsonResponse(_worksJson(const []));
      });

      await tester.pumpWidget(
        harness.wrap(
          TagBrowseScreen(
            initialTag: const Tag(id: 500, name: '舔耳'),
            api: ApiClient(adapter: adapter),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(adapter.requests.last.uri.path, '/api/tags/500/works');
      expect(find.text('Ear Licking Only'), findsOneWidget);

      harness.settings.showNsfw = false;
      await tester.pumpAndSettle();
      expect(
        Uri.decodeComponent(adapter.requests.last.uri.path),
        r'/api/search/$tag:舔耳$ $-age:adult$',
      );
      expect(find.text('SFW Ear Licking'), findsOneWidget);
      expect(find.text('Ear Licking Only'), findsNothing);

      final asmrChip = find.widgetWithText(FilterChip, 'ASMR');
      await tester.scrollUntilVisible(
        asmrChip,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(asmrChip);
      await tester.pumpAndSettle();
      await tester.tap(asmrChip);
      await tester.pumpAndSettle();

      expect(find.text('SFW ASMR Ear Licking'), findsOneWidget);
      expect(find.text('SFW Ear Licking'), findsNothing);

      await harness.dispose(tester);
    },
  );

  testWidgets(
    'TagBrowseScreen preserves non-bundled initialTag in chip bar and search query',
    (tester) async {
      final harness = await _TagHarness.create(
        prefsValues: {'content.showNsfw': false},
      );
      final adapter = TestAdapter(
        (_) => jsonResponse(
          _worksJson([
            {'id': 20, 'title': 'Custom Tag Work'},
          ]),
        ),
      );

      await tester.pumpWidget(
        harness.wrap(
          TagBrowseScreen(
            initialTag: const Tag(id: 99998, name: '冷门自定义标签'),
            api: ApiClient(adapter: adapter),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(FilterChip, '冷门自定义标签'), findsOneWidget);
      expect(
        Uri.decodeComponent(adapter.requests.last.uri.path),
        r'/api/search/$tag:冷门自定义标签$ $-age:adult$',
      );
      expect(find.text('Custom Tag Work'), findsOneWidget);

      await harness.dispose(tester);
    },
  );

  testWidgets(
    'tapping a hot tag in SearchScreen opens TagBrowseScreen and queries that tag',
    (tester) async {
      final harness = await _TagHarness.create();
      final adapter = TestAdapter((request) {
        if (request.uri.path == '/api/tags/500/works') {
          return jsonResponse(
            _worksJson([
              {'id': 30, 'title': 'Tagged Audio Result'},
            ]),
          );
        }
        return jsonResponse(
          _worksJson([
            {'id': 99, 'title': 'Unfiltered Hot Audio'},
          ]),
        );
      });

      await tester.pumpWidget(
        harness.wrap(SearchScreen(api: ApiClient(adapter: adapter))),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('# Ear Licking'));
      await tester.pumpAndSettle();

      expect(adapter.requests.single.uri.path, '/api/tags/500/works');
      expect(find.text('Tagged Audio Result'), findsOneWidget);
      expect(find.text('Unfiltered Hot Audio'), findsNothing);

      await harness.dispose(tester);
    },
  );
}
