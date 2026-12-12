import 'dart:ffi';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api/api_client.dart';
import '../core/logging/diagnostic_logger.dart';
import '../l10n/app_localizations.dart';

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
    final os =
        RegExp(r'SDK [0-9]+|Android [0-9.]+')
            .firstMatch(Platform.operatingSystemVersion)
            ?.group(0) ??
        Platform.operatingSystem;
    final text =
        'Mimori ${widget.version} · $os · ${Abi.current()} · ${api.preferredIndex ?? "auto"} ${api.baseUrlHost}\n${log.report(errors: errors)}';
    return Scaffold(
      appBar: AppBar(
        title: Text(l('diagnostics')),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy),
            onPressed: () => Clipboard.setData(ClipboardData(text: text)),
          ),
          IconButton(
            icon: const Icon(Icons.share),
            onPressed: () => SharePlus.instance.share(ShareParams(text: text)),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () => setState(log.clear),
          ),
        ],
      ),
      body: Column(
        children: [
          SwitchListTile(
            title: Text(l('onlyErrors')),
            value: errors,
            onChanged: (v) => setState(() => errors = v),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(text),
            ),
          ),
        ],
      ),
    );
  }
}
