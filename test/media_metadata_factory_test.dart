import 'package:flutter_test/flutter_test.dart';
import 'package:mimori/core/playback/media_metadata_factory.dart';

void main() {
  test('private media metadata drops artwork and identifying fields', () {
    for (final hidden in [true, false]) {
      final m = MediaMetadataFactory.create(
        id: '1',
        title: 'title',
        album: 'album',
        artist: 'artist',
        cover: 'https://a.test',
        privateTitle: hidden ? 'Listening' : null,
      );
      expect(m.title, hidden ? 'Listening' : 'title');
      expect(m.album, hidden ? null : 'album');
      expect(m.artist, hidden ? 'Mimori' : 'artist');
      expect(m.artUri, hidden ? null : Uri.parse('https://a.test'));
    }
  });
}
