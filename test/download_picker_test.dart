import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimori/core/models/track.dart';
import 'package:mimori/core/playback/smart_playback_selector.dart';
import 'package:mimori/widgets/download_picker_sheet.dart';
import 'package:mimori/core/utils/formatters.dart';

void main() {
  testWidgets('picker excludes saved and queued files and applies the plan', (
    tester,
  ) async {
    final tracks = [
      for (final hash in ['a', 'b', 'c', 'd'])
        AudioTrack(
          node: TrackNode(
            type: 'audio',
            title: '$hash.mp3',
            hash: hash,
            size: hash == 'd' ? null : 1024,
          ),
          folderPath: [hash == 'd' ? 'bonus' : 'main'],
        ),
    ];
    Set<String>? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked = await pickDownloads(
                  context,
                  tracks,
                  SmartPlaybackSelector.select(tracks),
                  {'a'},
                  {'b'},
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining(Fmt.size(3072)), findsOneWidget);
    expect(find.textContaining('大小未知'), findsOneWidget);
    await tester.tap(find.text('main'));
    await tester.pumpAndSettle();
    expect(find.text('已全部下载'), findsOneWidget);
    expect(find.text('已在队列'), findsOneWidget);
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.textContaining('(2)'), findsOneWidget);
    await tester.tap(find.text('智能选中正片'));
    await tester.pump();
    await tester.tap(find.textContaining('(1)'));
    await tester.pumpAndSettle();
    expect(picked, {'c'});
  });
}
