import 'dart:collection';
import 'dart:convert';

enum DiagnosticEvent {
  networkFailure,
  networkSwitch,
  playerError,
  playerRefresh,
  cacheHit,
  cacheFallback,
  downloadFailed,
  downloadWifi,
  downloadRestart,
  subtitleMatched,
  subtitleAmbiguous,
  subtitleMissing,
  subtitleEncoding,
  subtitleError,
}

class DiagnosticLogger {
  static final instance = DiagnosticLogger();
  final _lines = Queue<({String text, bool error})>();
  int _bytes = 0;
  void clear() {
    _lines.clear();
    _bytes = 0;
  }

  // 仅接受枚举与数字，避免请求、异常正文和本地路径进入缓冲区。
  void log(
    DiagnosticEvent event, {
    int? status,
    int? route,
    int? elapsedMs,
    bool error = false,
  }) {
    final name = event.name;
    final line = jsonEncode({
      'ts': DateTime.now().toUtc().toIso8601String(),
      'level': error ? 'error' : 'info',
      'component': name.split(RegExp('[A-Z]')).first,
      'event': name,
      'statusCode': ?status,
      'route': ?route,
      'elapsedMs': ?elapsedMs,
    });
    _lines.add((text: line, error: error));
    _bytes += line.length + 1;
    while (_lines.length > 1000 || _bytes > 1048576) {
      _bytes -= _lines.removeFirst().text.length + 1;
    }
  }

  String report({bool errors = false}) =>
      _lines.where((l) => !errors || l.error).map((l) => l.text).join('\n');
}
