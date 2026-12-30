import 'dart:async';
import 'dart:math' as math;

/// One queued background job identified by a stable id (e.g. an item id).
class QueuedJob {
  QueuedJob({required this.id, required this.task, required this.completer});

  final String id;
  final Future<void> Function() task;
  final Completer<void> completer;

  /// Number of attempts already executed, including the first attempt.
  int attempts = 0;
}

/// Error delivered to a completer when a still-pending job is cancelled
/// before it starts running. An active job cannot be interrupted this way.
class TaskCancelledException implements Exception {
  TaskCancelledException(this.id);

  /// Id of the cancelled job.
  final String id;

  @override
  String toString() => 'TaskQueue: job "$id" was cancelled before it ran';
}

/// A small FIFO background queue with bounded concurrency, deduplication,
/// bounded retry and exponential backoff. Used for AI organization and
/// embedding jobs so a large library does not launch an unbounded number of
/// parallel provider calls.
///
/// The queue does not know about persistence; callers handle any final
/// failure through the submitted future's error channel. Jobs that exhaust
/// the retry budget are retained and can be re-submitted via [retryFailed].
class TaskQueue {
  TaskQueue({
    this.maxConcurrency = 2,
    this.maxRetries = 2,
    this.retryDelay = const Duration(milliseconds: 120),
    this.backoffFactor = 2.0,
    this.maxRetryDelay,
  }) : assert(maxConcurrency >= 1),
       assert(maxRetries >= 0),
       assert(backoffFactor >= 1);

  /// Maximum number of jobs awaited at the same time.
  final int maxConcurrency;

  /// Extra attempts after the first failure; total attempts = `maxRetries + 1`.
  final int maxRetries;

  /// Base delay before the first retry; later delays grow by [backoffFactor].
  final Duration retryDelay;

  /// Multiplier applied to the base delay on each successive retry. A factor
  /// of 1 keeps the original flat delay.
  final double backoffFactor;

  /// Optional upper bound for a backoff delay so retry waits never grow past
  /// this cap; null leaves the delay uncapped.
  final Duration? maxRetryDelay;

  final List<QueuedJob> _pending = [];
  final List<QueuedJob> _active = [];
  final List<QueuedJob> _failedJobs = [];
  final Map<String, Object> _failedErrors = {};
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

  /// Ids of jobs retained after exhausting the retry budget; see [retryFailed].
  List<String> get failedJobIds =>
      List.unmodifiable(_failedJobs.map((j) => j.id));

  /// Ids of jobs still waiting in FIFO order, for queue-state inspection.
  List<String> get pendingJobIds =>
      List.unmodifiable(_pending.map((j) => j.id));

  /// Ids of jobs currently running, in start order, for queue-state inspection.
  List<String> get activeJobIds => List.unmodifiable(_active.map((j) => j.id));

  /// Retained error for a job that exhausted the retry budget, or null when
  /// the job succeeded, is still pending/active, or has been requeued.
  Object? failureErrorFor(String id) => _failedErrors[id];

  /// Readable message for [failureErrorFor]; null when there is no retained error.
  String? failureMessageFor(String id) {
    final error = _failedErrors[id];
    if (error == null) return null;
    final message = error.toString().trim();
    return message.isEmpty ? null : message;
  }

  /// Active jobs that have already failed at least once and are either waiting
  /// through a retry backoff interval or running their next retry attempt.
  int get retryingCount => _active.where((job) => job.attempts > 0).length;

  /// Executed attempts so far for the job identified by [id]; 0 when the id
  /// is unknown, still unsubmitted, or its record has already been dropped.
  int attemptsFor(String id) {
    for (final job in [..._pending, ..._active, ..._failedJobs]) {
      if (job.id == id) return job.attempts;
    }
    return 0;
  }

  /// True when no job is waiting or running.
  bool get isIdle => _pending.isEmpty && _active.isEmpty;

  /// Backoff delay before the retry following zero-based [attempt]
  /// (0 = first retry). Scales the base delay by [backoffFactor] and caps it
  /// at [maxRetryDelay] when set.
  Duration retryDelayForAttempt(int attempt) {
    final scaled = retryDelay * math.pow(backoffFactor, attempt).toDouble();
    if (maxRetryDelay != null && scaled > maxRetryDelay!) {
      return maxRetryDelay!;
    }
    return scaled;
  }

  /// Submits [task] under [id]. A job with the same id that is already pending
  /// or active is ignored, so repeated submissions do not duplicate work.
  /// The returned future completes when the job settles (success or final
  /// failure); on final failure it completes with the last thrown error.
  Future<void> submit(String id, Future<void> Function() task) {
    if (_queuedIds.contains(id)) return Future<void>.value();
    // Drop any retained failure record from a previous run so the resubmitted
    // job starts a clean lifecycle; the retained failure counter follows.
    final retained = _failedJobs.indexWhere((j) => j.id == id);
    if (retained >= 0) {
      _failedJobs.removeAt(retained);
      _failedErrors.remove(id);
      if (_failed > 0) _failed--;
    }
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
        if (attempt < maxRetries) {
          await Future.delayed(retryDelayForAttempt(attempt));
        }
      }
    }
    _settle(job, success: false, error: lastError);
  }

  /// Cancels a job that is still waiting in the pending queue. Returns true
  /// when a pending job was removed; an active job cannot be interrupted and
  /// an unknown id returns false. The completer completes with a
  /// [TaskCancelledException], and the id is released so the job can be
  /// resubmitted later.
  bool cancel(String id) {
    final index = _pending.indexWhere((j) => j.id == id);
    if (index < 0) return false;
    final job = _pending.removeAt(index);
    _queuedIds.remove(id);
    _failedErrors.remove(id);
    if (!job.completer.isCompleted) {
      job.completer.completeError(TaskCancelledException(id));
    }
    _notify();
    return true;
  }

  void _settle(QueuedJob job, {required bool success, Object? error}) {
    _active.remove(job);
    _queuedIds.remove(job.id);
    if (success) {
      _succeeded++;
      _failedErrors.remove(job.id);
      job.completer.complete();
    } else {
      _failed++;
      final settledError =
          error ?? StateError('Job ${job.id} failed without an error');
      _failedErrors[job.id] = settledError;
      _failedJobs.add(job);
      job.completer.completeError(settledError);
    }
    _notify();
    _pump();
  }

  /// Re-submits every job that previously exhausted the retry budget under a
  /// fresh completer and attempt budget. Returns the number of jobs requeued.
  /// The retained failure counter resets so the observer counts the new run;
  /// duplicate ids still deduplicate against anything currently pending/active.
  Future<int> retryFailed() async {
    if (_failedJobs.isEmpty) return 0;
    final jobs = List<QueuedJob>.of(_failedJobs);
    _failedJobs.clear();
    _failed = 0;
    for (final old in jobs) {
      _failedErrors.remove(old.id);
      final fresh = QueuedJob(
        id: old.id,
        task: old.task,
        completer: Completer<void>(),
      );
      _pending.add(fresh);
      _queuedIds.add(old.id);
    }
    _notify();
    _pump();
    return jobs.length;
  }

  /// Removes a retained failed job from the failure list without requeuing
  /// it. Returns true when a retained job was cleared; false for an unknown id.
  /// The retained error record is dropped and the failure counter follows.
  bool clearFailed(String id) {
    final index = _failedJobs.indexWhere((j) => j.id == id);
    if (index < 0) return false;
    _failedJobs.removeAt(index);
    _failedErrors.remove(id);
    if (_failed > 0) _failed--;
    _notify();
    return true;
  }

  /// Clears every retained failed job without requeuing them. Used to
  /// dismiss permanent failures the user does not want to retry.
  void clearAllFailed() {
    _failedJobs.clear();
    _failedErrors.clear();
    _failed = 0;
    _notify();
  }

  /// Cancels every still-pending job; active jobs run to completion. Returns
  /// the number of pending jobs cancelled. Each completer completes with a
  /// [TaskCancelledException] and its id is released for resubmission.
  int cancelPending() {
    if (_pending.isEmpty) return 0;
    final cancelled = _pending.length;
    for (final job in _pending) {
      _queuedIds.remove(job.id);
      _failedErrors.remove(job.id);
      if (!job.completer.isCompleted) {
        job.completer.completeError(TaskCancelledException(job.id));
      }
    }
    _pending.clear();
    _notify();
    return cancelled;
  }

  void _notify() => onChanged?.call();
}
