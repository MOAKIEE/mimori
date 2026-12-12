import 'dart:convert';

import '../models/track.dart';

enum SelectionConfidence { high, low }

enum SePreference { any, withSe, withoutSe }

enum FolderContent { main, bonus, sample, aftertalk, unknown }

FolderContent _content(String name) {
  final s = name.toLowerCase();
  if (RegExp('sample|trial|试听|試聴|体験').hasMatch(s)) return FolderContent.sample;
  if (RegExp('after[ _-]?talk|フリートーク|キャストトーク').hasMatch(s)) {
    return FolderContent.aftertalk;
  }
  if (RegExp('特典|赠品|おまけ|オマケ|bonus|extra').hasMatch(s)) {
    return FolderContent.bonus;
  }
  if (RegExp('本編|正片|main').hasMatch(s)) return FolderContent.main;
  return FolderContent.unknown;
}

final _disc = RegExp(r'\b(?:dis[ck]|cd)[ _.-]*(\d+)\b', caseSensitive: false);

class FolderCandidate {
  FolderCandidate(this.path, this.tracks, this.order);
  final List<String> path;
  final List<AudioTrack> tracks;
  final int order;
  late final label = path.join(' / ');
  late final content = _content(label);
  late final se =
      RegExp(
        'se[ _-]?(なし|無し|無|off)|无音效|without[ _-]?se|no[ _-]?se',
        caseSensitive: false,
      ).hasMatch(label)
      ? SePreference.withoutSe
      : RegExp(
          'se[ _-]?(あり|有|付き|on)|有音效|with[ _-]?se|\\bse\\b',
          caseSensitive: false,
        ).hasMatch(label)
      ? SePreference.withSe
      : SePreference.any;
  late final format = _format();
  String _format() {
    final counts = <String, int>{};
    for (final t in tracks) {
      if (![
        FolderContent.unknown,
        FolderContent.main,
      ].contains(_content(t.title))) {
        continue;
      }
      if (t.title.contains('.')) {
        counts.update(
          t.title.split('.').last.toLowerCase(),
          (v) => v + 1,
          ifAbsent: () => 1,
        );
      }
    }
    return counts.isEmpty
        ? ''
        : counts.keys.reduce((a, b) => counts[a]! >= counts[b]! ? a : b);
  }

  late final disc = int.tryParse(_disc.firstMatch(label)?.group(1) ?? '');
  late final series = label.replaceAll(_disc, '#');
}

class SmartPlaybackPlan {
  SmartPlaybackPlan(
    this.selectedFolders,
    List<FolderCandidate> all,
    this.reasonCodes, {
    this.confidence = SelectionConfidence.high,
  }) : alternatives = all.where((f) => !selectedFolders.contains(f)).toList();
  final List<FolderCandidate> selectedFolders, alternatives;
  final List<String> reasonCodes;
  final SelectionConfidence confidence;
  late final tracks = selectedFolders.expand((f) => f.tracks).toList();
}

class SmartPlaybackSelector {
  static List<FolderCandidate> folders(Iterable<AudioTrack> tracks) {
    final map = <String, FolderCandidate>{};
    for (final t in tracks) {
      map
          .putIfAbsent(
            jsonEncode(t.folderPath),
            () => FolderCandidate(t.folderPath, [], map.length),
          )
          .tracks
          .add(t);
    }
    return map.values.toList();
  }

  static SmartPlaybackPlan select(
    Iterable<AudioTrack> tracks, {
    List<String>? remembered,
    SePreference se = SePreference.any,
    List<String> formats = const ['mp3', 'flac', 'wav'],
    bool lowQuality = false,
  }) {
    final all = folders(tracks);
    for (final f in all) {
      if (jsonEncode(f.path) == jsonEncode(remembered)) {
        return SmartPlaybackPlan([f], all, ['remembered']);
      }
    }
    final reasons = <String>[];
    var pool = all
        .where(
          (f) => ![
            FolderContent.sample,
            FolderContent.aftertalk,
          ].contains(f.content),
        )
        .toList();
    if (pool.isEmpty) {
      return SmartPlaybackPlan([], all, [
        'noMain',
      ], confidence: SelectionConfidence.low);
    }
    if (pool.any((f) => f.content != FolderContent.bonus)) {
      pool.removeWhere((f) => f.content == FolderContent.bonus);
    }
    if (se != SePreference.any) {
      final matches = pool.where((f) => f.se == se).toList();
      if (matches.isEmpty) {
        reasons.add('seFallback');
      } else {
        pool = matches;
        reasons.add(se.name);
      }
    }
    if (pool.any((f) => f.content == FolderContent.main)) {
      pool.removeWhere((f) => f.content != FolderContent.main);
    }
    final priority = [
      if (lowQuality) ...['mp3', 'm4a'],
      ...formats,
    ];
    int rank(FolderCandidate f) {
      final i = priority.indexOf(f.format);
      return i < 0 ? priority.length : i;
    }

    pool.sort(
      (a, b) => rank(a).compareTo(rank(b)) != 0
          ? rank(a).compareTo(rank(b))
          : a.order.compareTo(b.order),
    );
    final first = pool.first;
    final chosen =
        pool
            .where(
              (f) =>
                  f == first ||
                  first.disc != null &&
                      f.series == first.series &&
                      f.format == first.format,
            )
            .toList()
          ..sort((a, b) => (a.disc ?? 0).compareTo(b.disc ?? 0));
    final ambiguous = pool.any(
      (f) => !chosen.contains(f) && rank(f) == rank(first),
    );
    return SmartPlaybackPlan(
      chosen,
      all,
      [...reasons, first.format, if (chosen.length > 1) 'multiDisc'],
      confidence: ambiguous
          ? SelectionConfidence.low
          : SelectionConfidence.high,
    );
  }
}
