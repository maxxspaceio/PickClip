import 'dart:async';

/// One queued background job identified by a stable id (e.g. an item id).
class QueuedJob {
  QueuedJob({
    required this.id,
    required this.task,
    required this.completer,
  });

  final String id;
  final Future<void> Function() task;
  final Completer<void> completer;

  /// Number of attempts already executed, including the first attempt.
  int attempts = 0;
}

/// A small FIFO background queue with bounded concurrency, deduplication and
/// bounded retry. Used for AI organization and embedding jobs so a large
/// library does not launch an unbounded number of parallel provider calls.
///
/// The queue does not know about persistence; callers handle any final
/// failure through the submitted future's error channel.
class TaskQueue {
  TaskQueue({
    this.maxConcurrency = 2,
    this.maxRetries = 2,
    this.retryDelay = const Duration(milliseconds: 120),
  })  : assert(maxConcurrency >= 1),
        assert(maxRetries >= 0);

  /// Maximum number of jobs awaited at the same time.
  final int maxConcurrency;

  /// Extra attempts after the first failure; total attempts = `maxRetries + 1`.
  final int maxRetries;

  /// Delay between retry attempts.
  final Duration retryDelay;

  final List<QueuedJob> _pending = [];
  final List<QueuedJob> _active = [];
  final Set<String> _queuedIds = {};

  int _succeeded = 0;
  int _failed = 0;

  /// Invoked after enqueue, completion or failure so an observer can refresh
  /// its UI. No-op by default.
  void Function()? onChanged;

  int get pendingCount => _pending.length;
  int get activeCount => _active.length;
  int get succeededCount => _succeeded;
  int get failedCount => _failed;

  /// True when no job is waiting or running.
  bool get isIdle => _pending.isEmpty && _active.isEmpty;

  /// Submits [task] under [id]. A job with the same id that is already pending
  /// or active is ignored, so repeated submissions do not duplicate work.
  /// The returned future completes when the job settles (success or final
  /// failure); on final failure it completes with the last thrown error.
  Future<void> submit(String id, Future<void> Function() task) {
    if (_queuedIds.contains(id)) return Future<void>.value();
    final completer = Completer<void>();
    final job = QueuedJob(id: id, task: task, completer: completer);
    _pending.add(job);
    _queuedIds.add(id);
    _notify();
    _pump();
    return completer.future;
  }

  /// Starts waiting jobs up to the concurrency limit.
  void _pump() {
    while (_active.length < maxConcurrency && _pending.isNotEmpty) {
      final job = _pending.removeAt(0);
      _active.add(job);
      unawaited(_run(job));
    }
    _notify();
  }

  Future<void> _run(QueuedJob job) async {
    Object? lastError;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        await job.task();
        _settle(job, success: true);
        return;
      } catch (error) {
        lastError = error;
        job.attempts = attempt + 1;
        if (attempt < maxRetries) await Future.delayed(retryDelay);
      }
    }
    _settle(job, success: false, error: lastError);
  }

  void _settle(QueuedJob job, {required bool success, Object? error}) {
    _active.remove(job);
    _queuedIds.remove(job.id);
    if (success) {
      _succeeded++;
      job.completer.complete();
    } else {
      _failed++;
      job.completer.completeError(
        error ?? StateError('Job ${job.id} failed without an error'),
      );
    }
    _notify();
    _pump();
  }

  void _notify() => onChanged?.call();
}
