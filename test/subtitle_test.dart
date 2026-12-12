import 'package:mimori/core/utils/subtitle_decoder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mimori/core/models/subtitle.dart';

void main() {
  test('independent offsets select by overlap and active time', () {
    const other = [SubtitleCue(0, 800, 'a'), SubtitleCue(800, 2200, 'b')];
    const cue = SubtitleCue(0, 1200, 'x');
    expect(Subtitles.overlap(other, cue, 0), 'a');
    expect(Subtitles.overlap(other, cue, 500), 'b');
    expect(Subtitles.activeIndex(other, 900, offsetMs: 200), 0);
  });
  test('BOMs, broken UTF-16 and cue limit', () async {
    for (final b in [
      [239, 187, 191, 228, 184, 173],
      [255, 254, 45, 78],
      [254, 255, 78, 45],
    ]) {
      expect((await SubtitleDecoder.candidates(b)).values.single, '中');
    }
    await expectLater(
      SubtitleDecoder.candidates([255, 254, 1]),
      throwsFormatException,
    );
    expect(Subtitles.parse('[00:01]x\n' * 20001), hasLength(20000));
  });

  test('SRT multi-line captions respect gaps and signed user offset', () {
    final cues = Subtitles.parse(
      '1\r\n00:00:01,200 --> 00:00:03,400\r\nHello\r\nworld\r\n\r\n2\r\n00:00:05,000 --> 00:00:06,000\r\n<i>Bye</i>',
    );
    expect(cues.first.text, 'Hello\nworld');
    expect(cues.last.text, 'Bye');
    expect(Subtitles.activeIndex(cues, 1000), -1);
    expect(Subtitles.activeIndex(cues, 2000), 0);
    expect(Subtitles.activeIndex(cues, 4000), -1);
    expect(Subtitles.activeIndex(cues, 5500, offsetMs: 1000), -1);
    expect(Subtitles.activeIndex(cues, 6500, offsetMs: 1000), 1);
  });
  test('VTT identifiers and settings are parsed without rendering markup', () {
    final cues = Subtitles.parse(
      'WEBVTT\n\nintro\n00:01.000 --> 00:02.000 align:start\n<v speaker>Hello &amp; welcome</v>',
    );
    expect(cues.single.startMs, 1000);
    expect(cues.single.text, 'Hello & welcome');
  });
  test(
    'LRC supports repeated timestamps, metadata offset and timed blank lines',
    () {
      final cues = Subtitles.parse(
        '[ar:Artist]\n[offset:-200]\n[00:01.20][00:03.400]Hello\n[00:05.00]\n[00:06.000]End',
      );
      expect(cues.map((c) => c.startMs), [1000, 3200, 4800, 5800]);
      expect(cues[1].endMs, 4800);
      expect(cues[2].text, '');
    },
  );
  test('malformed subtitle input is rejected', () {
    expect(() => Subtitles.parse('not a subtitle'), throwsFormatException);
    expect(
      () => Subtitles.parse('00:00:03 --> 00:00:01\nWrong'),
      throwsFormatException,
    );
  });
}
