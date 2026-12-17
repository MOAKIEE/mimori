import 'package:flutter/foundation.dart';

import '../state/library_state.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api/api_client.dart';
import '../core/models/common.dart';
import '../core/models/work.dart';
import '../l10n/app_localizations.dart';
import '../state/auth_state.dart';
import '../state/settings_state.dart';
import '../state/work_feed.dart';
import '../widgets/common.dart';
import '../widgets/player_scaffold.dart';
import '../widgets/work_grid.dart';
import 'tag_picker_screen.dart';

/// 按标签浏览：顶部标签条 + 结果列表。
class TagBrowseScreen extends StatefulWidget {
  const TagBrowseScreen({
    super.key,
    this.initialTag,
    this.kind,
    this.remoteId,
    this.name,
    this.query,
    this.api,
  });
  final String? kind, remoteId, name;
  final WorkQuery? query;
  final ApiClient? api;

  final Tag? initialTag;

  @override
  State<TagBrowseScreen> createState() => _TagBrowseScreenState();
}

class _TagBrowseScreenState extends State<TagBrowseScreen> {
  late final BrowseController _controller;
  late List<int> _selected;
  bool _listMode = false;
  bool? _showNsfw;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialTag == null ? [] : [widget.initialTag!.id];
    if (widget.query != null) _selected = [...widget.query!.tags];
    final initialTag = widget.initialTag;
    final circleId = widget.kind == 'circle'
        ? int.tryParse(widget.remoteId ?? '')
        : null;
    final vaId = widget.kind == 'va' ? widget.remoteId : null;
    final displayName = widget.name?.trim();
    _controller = BrowseController(
      api: widget.api,
      initial:
          widget.query ??
          WorkQuery(
            tags: _selected,
            vas: [if (vaId != null && vaId.isNotEmpty) vaId],
            circles: [?circleId],
            tagNames: {
              if (initialTag != null && initialTag.searchName.isNotEmpty)
                initialTag.id: initialTag.searchName,
            },
            circleNames: {
              if (circleId != null &&
                  displayName != null &&
                  displayName.isNotEmpty)
                circleId: displayName,
            },
            vaNames: {
              if (vaId != null &&
                  vaId.isNotEmpty &&
                  displayName != null &&
                  displayName.isNotEmpty)
                vaId: displayName,
            },
          ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final showNsfw = context.watch<SettingsState>().showNsfw;
    if (_showNsfw == showNsfw) return;
    _showNsfw = showNsfw;
    _controller.setShowNsfw(showNsfw).ignore();
  }

  Map<int, String> _resolvedTagNames(Iterable<int> ids) {
    final auth = context.read<AuthState>();
    final out = <int, String>{..._controller.query.tagNames};
    final initial = widget.initialTag;
    if (initial != null && initial.searchName.isNotEmpty) {
      out.putIfAbsent(initial.id, () => initial.searchName);
    }
    for (final id in ids) {
      final name = auth.tagSearchName(id);
      if (name != null && name.isNotEmpty) out[id] = name;
    }
    return out;
  }

  void _reload(bool showNsfw) {
    _controller.update(
      _controller.query.copyWith(
        tags: _selected,
        tagNames: _resolvedTagNames(_selected),
        nsfw: showNsfw ? null : false,
        clearNsfw: showNsfw,
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  AppLang get _lang {
    switch (Localizations.localeOf(context).languageCode) {
      case 'ja':
        return AppLang.ja;
      case 'en':
        return AppLang.en;
      default:
        return AppLang.zh;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final settings = context.watch<SettingsState>();
    final auth = context.watch<AuthState>();
    final lang = _lang;

    // 顶部标签条：已选标签优先，其后是热门标签，按 id 去重保序。
    final byId = {
      if (widget.initialTag != null) widget.initialTag!.id: widget.initialTag!,
      for (final t in auth.tags) t.id: t,
    };
    final ordered = <Tag>[
      for (final id in _selected)
        if (byId[id] != null) byId[id]!,
      for (final t in auth.tags.take(40))
        if (!_selected.contains(t.id)) t,
    ];
    final seen = <int>{};
    final tags = [
      for (final t in ordered)
        if (seen.add(t.id)) t,
    ];

    final lib = context.read<LibraryState?>();
    final kind = widget.kind ?? 'tag';
    final id =
        widget.remoteId ??
        (_selected.length == 1 ? _selected.first.toString() : null);
    final name =
        widget.name ??
        (id == null
            ? null
            : byId[int.tryParse(id)]?.label(lang) ??
                  widget.initialTag?.name ??
                  id);
    return PlayerScaffold(
      appBar: AppBar(
        title: Text(
          widget.name ??
              (_selected.isEmpty
                  ? l('tag.browse')
                  : l('tag.selectedCount', {'n': _selected.length})),
        ),
        actions: [
          if (lib != null && id != null && name != null)
            FutureBuilder(
              future: lib.facets(),
              builder: (context, snapshot) {
                final saved =
                    snapshot.data?.any(
                      (r) => r['kind'] == kind && r['remote_id'] == id,
                    ) ??
                    false;
                return IconButton(
                  icon: Icon(saved ? Icons.star : Icons.star_border),
                  onPressed: () async {
                    await lib.follow(kind, id, name, !saved);
                    if (mounted) setState(() {});
                  },
                );
              },
            ),
          if (lib != null && _selected.isNotEmpty)
            IconButton(
              tooltip: l('filtersSaved'),
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: () async {
                final q = _controller.query;
                final names = [
                  if (widget.name != null) widget.name!,
                  for (final i in _selected) byId[i]?.label(lang) ?? '$i',
                ];
                final value = {
                  'name': names.join(' + '),
                  'tags': _selected,
                  'vas': q.vas,
                  'circles': q.circles,
                  'tagNames': {
                    for (final i in _selected)
                      if ((byId[i]?.searchName ?? q.tagNames[i]) case final n?
                          when n.isNotEmpty)
                        '$i': n,
                  },
                  'circleNames': {
                    for (final entry in q.circleNames.entries)
                      '${entry.key}': entry.value,
                  },
                  'vaNames': q.vaNames,
                };
                final items = await _filters(lib);
                items.removeWhere(
                  (e) =>
                      listEquals((e['tags'] as List), _selected) &&
                      listEquals((e['vas'] as List), q.vas) &&
                      listEquals((e['circles'] as List), q.circles),
                );
                await lib.writeDocument('savedFilters', {
                  'schemaVersion': 1,
                  'items': [value, ...items],
                });
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(l('filtersSaved'))));
                }
              },
            ),

          IconButton(
            tooltip: _listMode ? l('browse.gridView') : l('browse.listView'),
            onPressed: () => setState(() => _listMode = !_listMode),
            icon: Icon(
              _listMode ? Icons.grid_view_rounded : Icons.view_list_rounded,
            ),
          ),
          IconButton(
            tooltip: l('tag.searchHint'),
            onPressed: _openPicker,
            icon: const Icon(Icons.manage_search_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 46,
            child: tags.isEmpty
                ? const SizedBox.shrink()
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    itemCount: tags.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, i) {
                      final tag = tags[i];
                      final selected = _selected.contains(tag.id);
                      return Center(
                        child: FilterChip(
                          label: Text(tag.label(lang)),
                          selected: selected,
                          onSelected: (_) => _toggle(tag.id),
                          visualDensity: VisualDensity.compact,
                        ),
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          Expanded(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => WorkFeedView(
                feed: _controller.works,
                columns: settings.gridColumns,
                listMode: _listMode,
                leadingSlivers: [
                  if (_selected.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        child: InkWell(
                          onTap: _openPicker,
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.manage_search_rounded,
                                  size: 18,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    l('tag.pickHint'),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _toggle(int id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected = [..._selected]..remove(id);
      } else {
        _selected = [id, ..._selected];
      }
    });
    final settings = context.read<SettingsState>();
    _reload(settings.showNsfw);
  }

  Future<void> _openPicker() async {
    final result = await Navigator.of(context).push<List<int>>(
      MaterialPageRoute(builder: (_) => TagPickerScreen(initial: _selected)),
    );
    if (result == null) return;
    setState(() => _selected = result);
    if (!mounted) return;
    _reload(context.read<SettingsState>().showNsfw);
  }
}

Future<List<Map>> _filters(LibraryState lib) async {
  final raw = await lib.readDocument('savedFilters');
  return raw is Map && raw['items'] is List
      ? (raw['items'] as List).whereType<Map>().toList()
      : <Map>[];
}

Map<K, String> _parseNameMap<K>(Object? raw, K? Function(String) parseKey) {
  if (raw is! Map) return const {};
  final out = <K, String>{};
  raw.forEach((k, v) {
    final key = parseKey('$k'.trim());
    final name = v?.toString().trim() ?? '';
    if (key != null && name.isNotEmpty) out[key] = name;
  });
  return out;
}

class FollowingScreen extends StatefulWidget {
  const FollowingScreen({super.key, this.filters = false});
  final bool filters;
  @override
  State<FollowingScreen> createState() => _FollowingState();
}

class _FollowingState extends State<FollowingScreen> {
  IconData _iconFor(String kind) => switch (kind) {
    'va' => Icons.record_voice_over_outlined,
    'circle' => Icons.groups_outlined,
    'tag' => Icons.sell_outlined,
    _ => Icons.bookmark_outline_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final lib = context.read<LibraryState>();
    final l = L10n.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l(widget.filters ? 'filtersSaved' : 'following')),
      ),
      body: FutureBuilder<List<Map>>(
        future: widget.filters ? _filters(lib) : lib.facets(),
        builder: (context, snapshot) {
          final rows = snapshot.data ?? [];
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (rows.isEmpty) {
            return EmptyView(
              message: l('common.noMore'),
              icon: widget.filters
                  ? Icons.bookmark_border_rounded
                  : Icons.star_border_rounded,
            );
          }
          final kinds = widget.filters
              ? ['filtersSaved']
              : ['va', 'circle', 'tag'];
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 24),
            children: [
              for (final kind in kinds) ...[
                if (rows
                    .where((r) => widget.filters || r['kind'] == kind)
                    .toList()
                    case final groupRows when groupRows.isNotEmpty) ...[
                  if (!widget.filters)
                    SectionHeader(title: l(kind), icon: _iconFor(kind)),
                  AppGroupCard(
                    margin: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      children: [
                        for (var i = 0; i < groupRows.length; i++) ...[
                          if (i > 0)
                            const Divider(indent: 56, endIndent: 16, height: 1),
                          Builder(
                            builder: (context) {
                              final row = groupRows[i];
                              return ListTile(
                                leading: Icon(_iconFor(kind), size: 20),
                                title: Text(
                                  '${row['display_name'] ?? row['name']}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () async {
                                  final id = row['remote_id']?.toString();
                                  final query = widget.filters
                                      ? WorkQuery(
                                          tags: (row['tags'] as List)
                                              .whereType<int>()
                                              .toList(),
                                          vas: (row['vas'] as List)
                                              .whereType<String>()
                                              .toList(),
                                          circles: (row['circles'] as List)
                                              .whereType<int>()
                                              .toList(),
                                          tagNames: _parseNameMap(
                                            row['tagNames'],
                                            int.tryParse,
                                          ),
                                          circleNames: _parseNameMap(
                                            row['circleNames'],
                                            int.tryParse,
                                          ),
                                          vaNames: _parseNameMap(
                                            row['vaNames'],
                                            (k) => k.isEmpty ? null : k,
                                          ),
                                        )
                                      : null;
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => TagBrowseScreen(
                                        query: query,
                                        kind: widget.filters ? null : kind,
                                        remoteId: id,
                                        name: row['display_name'] as String?,
                                        initialTag: kind == 'tag'
                                            ? Tag(
                                                id: int.parse(id!),
                                                name:
                                                    row['display_name']
                                                        as String,
                                              )
                                            : null,
                                      ),
                                    ),
                                  );
                                  if (mounted) setState(() {});
                                },
                                trailing: IconButton(
                                  icon: const Icon(Icons.remove_circle_outline),
                                  onPressed: () async {
                                    if (widget.filters) {
                                      await lib.writeDocument('savedFilters', {
                                        'schemaVersion': 1,
                                        'items': rows
                                            .where((e) => e != row)
                                            .toList(),
                                      });
                                    } else {
                                      await lib.follow(
                                        kind,
                                        row['remote_id'] as String,
                                        '',
                                        false,
                                      );
                                    }
                                    if (mounted) setState(() {});
                                  },
                                ),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}
