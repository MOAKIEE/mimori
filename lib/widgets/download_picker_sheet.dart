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
        final theme = Theme.of(c);
        final scheme = theme.colorScheme;
        Widget group(FolderCandidate f) {
          final ids = available(f.tracks);
          final count = ids.intersection(selected).length;
          final size = f.tracks.fold<int>(0, (s, t) => s + (t.node.size ?? 0));
          return Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              tilePadding: const EdgeInsets.symmetric(horizontal: 8),
              childrenPadding: const EdgeInsets.only(bottom: 6),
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
              title: Text(
                f.label.isEmpty ? '/' : f.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Text(
                [
                  l('detail.trackCount', {'n': f.tracks.length}),
                  Fmt.size(size),
                  if (f.tracks.any((t) => (t.node.size ?? 0) <= 0))
                    l('unknownSize'),
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              children: [
                const Divider(height: 1, indent: 12, endIndent: 12),
                for (final t in f.tracks)
                  CheckboxListTile(
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: const EdgeInsets.only(left: 16, right: 12),
                    title: Text(
                      t.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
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
            ),
          );
        }

        return SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.82,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    l('download.selectFiles'),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final entry in {
                        'pickMain': plan.tracks,
                        'pickAll': tracks,
                        'pickNone': <AudioTrack>[],
                      }.entries)
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                          ),
                          onPressed: () =>
                              update(() => selected = available(entry.value)),
                          child: Text(l(entry.key)),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 8),
                    children: groups.map(group).toList(),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: FilledButton(
                    onPressed: selected.isEmpty
                        ? null
                        : () => Navigator.pop(c, selected),
                    child: Text('${l('download.start')} (${selected.length})'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
