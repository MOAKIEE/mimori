import 'package:just_audio_background/just_audio_background.dart';

class MediaMetadataFactory {
  static MediaItem create({
    required String id,
    required String title,
    required String album,
    required String artist,
    required String cover,
    Duration? duration,
    String? privateTitle,
  }) => MediaItem(
    id: id,
    title: privateTitle ?? title,
    artist: privateTitle != null
        ? 'Mimori'
        : artist.isEmpty
        ? null
        : artist,
    album: privateTitle == null ? album : null,
    artUri: privateTitle == null && cover.isNotEmpty
        ? Uri.tryParse(cover)
        : null,
    duration: duration,
  );
}
