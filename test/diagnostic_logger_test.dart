import 'package:flutter_test/flutter_test.dart';
import 'package:mimori/core/logging/diagnostic_logger.dart';

void main() {
  test('bounded reports filter errors and clear', () {
    final log = DiagnosticLogger();
    for (int i = 0; i < 1200; i++) {
      log.log(DiagnosticEvent.cacheHit);
    }
    log.log(DiagnosticEvent.networkFailure, status: 429, error: true);
    expect(log.report().split('\n'), hasLength(1000));
    expect(log.report(errors: true), isNot(contains('cacheHit')));
    expect(log.report(errors: true), contains('429'));
    log.clear();
    expect(log.report(), isEmpty);
  });
}
