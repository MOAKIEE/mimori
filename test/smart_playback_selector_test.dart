import 'package:flutter_test/flutter_test.dart';
import 'package:mimori/core/models/track.dart';
import 'package:mimori/core/playback/smart_playback_selector.dart';

void main() {
  AudioTrack t(String folder, [String name = '01.mp3']) => AudioTrack(
    node: TrackNode(type: 'audio', title: name),
    folderPath: folder.isEmpty ? [] : [folder],
  );
  final select = SmartPlaybackSelector.select;
  test('root and extras', () {
    expect(select([t('')]).tracks, hasLength(1));
    expect(
      select([t('', '01.wav'), t('', '特典.mp3'), t('试听')])
          .selectedFolders
          .single
          .format,
      'wav',
    );
  });
  test('format, SE and explicit path', () {
    final a = [t('SEなし', '01.wav'), t('SEあり')];
    expect(select(a).tracks.single, a.last);
    expect(select(a, se: SePreference.withoutSe).tracks.single, a.first);
    expect(select(a, remembered: ['SEなし']).tracks.single, a.first);
    expect(
      select([a.first], se: SePreference.withSe).reasonCodes,
      contains('seFallback'),
    );
  });
  test('disc order, ambiguous language and repeated chapter numbers', () {
    final a = [t('Disc 2'), t('Disc 1'), t('bonus')];
    expect(select(a).tracks, [a[1], a[0]]);
    final p = select([t('中文'), t('日本語')]);
    expect(p.confidence, SelectionConfidence.low);
    expect(p.alternatives.single.tracks, hasLength(1));
  });
}
