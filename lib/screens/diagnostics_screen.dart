import 'dart:ffi';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api/api_client.dart';
import '../core/logging/diagnostic_logger.dart';
import '../l10n/app_localizations.dart';
import '../widgets/common.dart';

class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen(this.version, {super.key});
  final String version;
  @override
  State<DiagnosticsScreen> createState() => _DiagnosticsState();
}

class _DiagnosticsState extends State<DiagnosticsScreen> {
  bool errors = false;
  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final log = DiagnosticLogger.instance;
    final api = ApiClient.instance;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final os =
        RegExp(r'SDK [0-9]+|Android [0-9.]+')
            .firstMatch(Platform.operatingSystemVersion)
            ?.group(0) ??
        Platform.operatingSystem;
    final header =
        'Mimori ${widget.version} · $os · ${Abi.current()} · ${api.preferredIndex ?? "auto"} ${api.baseUrlHost}';
    final body = log.report(errors: errors);
    final text = '$header\n$body';
    return Scaffold(
      appBar: AppBar(
        title: Text(l('diagnostics')),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy_rounded),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(l('common.copied'))));
            },
          ),
          IconButton(
            icon: const Icon(Icons.share_rounded),
            onPressed: () => SharePlus.instance.share(ShareParams(text: text)),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () => setState(log.clear),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppGroupCard(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: SwitchListTile(
              secondary: const Icon(Icons.error_outline_rounded),
              title: Text(l('onlyErrors')),
              value: errors,
              onChanged: (v) => setState(() => errors = v),
            ),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                    child: SelectableText(
                      header,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(14),
                      child: SelectableText(
                        body.isEmpty ? l('common.noMore') : body,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          height: 1.5,
                          color: body.isEmpty
                              ? scheme.onSurfaceVariant
                              : scheme.onSurface,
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
}
