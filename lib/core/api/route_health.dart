class RouteHealthTracker {
  RouteHealthTracker(this.length, {DateTime Function()? clock})
    : _now = clock ?? DateTime.now;
  final int length;
  final DateTime Function() _now;
  final _failures = <int, int>{};
  final _until = <int, DateTime>{};
  final latencyMs = <int, int>{};
  final errors = <int, String>{};
  final _latest = <int, int>{};
  int _serial = 0;
  int begin() => ++_serial;
  List<int> order(int start) {
    final routes = List.generate(length, (i) => (start + i) % length);
    final now = _now();
    final ready = routes.where((i) => _until[i]?.isAfter(now) != true).toList();
    return ready.isEmpty ? routes : ready;
  }

  bool success(int index, int ticket, int ms) {
    if (ticket < (_latest[index] ?? 0)) return false;
    _latest[index] = ticket;
    _until.remove(index);
    _failures.remove(index);
    errors.remove(index);
    latencyMs[index] = ms;
    return true;
  }

  void fail(int index, int ticket, String reason) {
    if (ticket < (_latest[index] ?? 0)) return;
    _latest[index] = ticket;
    errors[index] = reason;
    final n = _failures.update(index, (n) => n + 1, ifAbsent: () => 1);
    _until[index] = _now().add(
      Duration(
        seconds: n == 1
            ? 30
            : n == 2
            ? 120
            : 300,
      ),
    );
  }

  void reset() {
    _failures.clear();
    _until.clear();
    errors.clear();
  }
}
