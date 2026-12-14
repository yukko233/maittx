/// Serializes native player commands while newer user intent cancels stale work.
/// A native seek cannot be cancelled once dispatched. Its result must settle
/// before the newest seek/play command runs, and must never resume old playback.
class ChartTransportQueue {
  int _generation = 0;
  Future<void> _tail = Future<void>.value();

  int get generation => _generation;
  int invalidate() => ++_generation;
  bool isCurrent(int generation) => generation == _generation;

  Future<void> run(
    int generation,
    Future<void> Function(bool Function() isCurrent) action,
  ) {
    final result = _tail.then((_) async {
      if (isCurrent(generation)) {
        await action(() => isCurrent(generation));
      }
    });
    // Report failure to this caller, but do not poison subsequent commands.
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
