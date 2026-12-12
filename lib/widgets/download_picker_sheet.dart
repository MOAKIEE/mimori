import 'package:flutter/material.dart';

import '../core/models/track.dart';
import '../core/playback/smart_playback_selector.dart';
import '../core/utils/formatters.dart';
import '../l10n/app_localizations.dart';

Future<Set<String>?> pickDownloads(
  BuildContext context,
  List<AudioTrack> tracks,
  SmartPlaybackPlan plan,
  Set<String> saved,
  Set<String> pending,
) {
  final l = L10n.of(context);
  final groups = SmartPlaybackSelector.folders(tracks);
  Set<String> available(Iterable<AudioTrack> list) => list
      .map((t) => t.hash)
      .nonNulls
      .where((h) => h.isNotEmpty && !saved.contains(h) && !pending.contains(h))
      .toSet();
  var selected = available(plan.tracks);
  return showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (c) => StatefulBuilder(
      builder: (c, update) {
        Widget group(FolderCandidate f) {
          final ids = available(f.tracks);
          final count = ids.intersection(selected).length;
          final size = f.tracks.fold<int>(0, (s, t) => s + (t.node.size ?? 0));
          return ExpansionTile(
            leading: Checkbox(
              tristate: true,
              value: count == 0
                  ? false
                  : count == ids.length
                  ? true
                  : null,
              onChanged: ids.isEmpty
                  ? null
                  : (_) => update(() {
                      if (count == ids.length) {
                        selected.removeAll(ids);
                      } else {
                        selected.addAll(ids);
                      }
                    }),
            ),
            title: Text(f.label.isEmpty ? '/' : f.label),
            subtitle: Text(
              [
                l('detail.trackCount', {'n': f.tracks.length}),
                Fmt.size(size),
                if (f.tracks.any((t) => (t.node.size ?? 0) <= 0))
                  l('unknownSize'),
              ].join(' · '),
            ),
            children: [
              for (final t in f.tracks)
                CheckboxListTile(
                  title: Text(t.title),
                  value: selected.contains(t.hash),
                  subtitle: saved.contains(t.hash)
                      ? Text(l('complete'))
                      : pending.contains(t.hash)
                      ? Text(l('inQueue'))
                      : null,
                  onChanged: !ids.contains(t.hash)
                      ? null
                      : (v) => update(() {
                          if (v == true) {
                            selected.add(t.hash!);
                          } else {
                            selected.remove(t.hash);
                          }
                        }),
                ),
            ],
          );
        }

        return SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.82,
            child: Column(
              children: [
                Wrap(
                  children: [
                    for (final entry in {
                      'pickMain': plan.tracks,
                      'pickAll': tracks,
                      'pickNone': <AudioTrack>[],
                    }.entries)
                      TextButton(
                        onPressed: () =>
                            update(() => selected = available(entry.value)),
                        child: Text(l(entry.key)),
                      ),
                  ],
                ),
                Expanded(child: ListView(children: groups.map(group).toList())),
                FilledButton(
                  onPressed: selected.isEmpty
                      ? null
                      : () => Navigator.pop(c, selected),
                  child: Text('${l('download.start')} (${selected.length})'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
