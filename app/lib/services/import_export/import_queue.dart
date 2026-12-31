import 'dart:async';

/// Lifecycle of one source record held by [ImportQueue].
enum ImportEntryStatus { pending, running, succeeded, failed, cancelled }

/// One source record queued for batch import. Provenance fields record where
/// the row came from so a failure can be shown per item rather than per file,
/// and [metadata] merges onto the imported item's own metadata.
class ImportEntry {
  ImportEntry({
    required this.id,
    required this.canonicalUrl,
    required this.sourceFile,
    required this.sourceIndex,
    this.title,
    this.sourceFields = const {},
    this.metadata = const {},
  }) : status = ImportEntryStatus.pending;

  /// Stable dedup key: the record's canonical URL.
  final String id;
  final String canonicalUrl;
  final String? title;

  /// File the record was parsed from; empty for ad-hoc pasted text.
  final String sourceFile;

  /// Zero-based row index inside [sourceFile].
  final int sourceIndex;

  /// Raw source column names → normalized semantic names captured for
  /// provenance (e.g. `folder` → `collection`, `tags` → `tag`).
  final Map<String, String> sourceFields;

  /// Extra metadata merged onto the imported item; does not replace the item's
  /// own fields.
  final Map<String, dynamic> metadata;

  ImportEntryStatus status;
  String? error;
  DateTime? failedAt;

  /// Number of executions, including the first attempt.
  int attempts = 0;

  bool get isTerminal =>
      status == ImportEntryStatus.succeeded ||
      status == ImportEntryStatus.failed ||
      status == ImportEntryStatus.cancelled;

  bool get isFailed => status == ImportEntryStatus.failed;

  /// Provenance metadata merged onto the imported item's metadata. Queue
  /// provenance is layered on top of any caller-supplied [metadata], so the
  /// file/row identity and source-column mapping cannot be overwritten by a
  /// parsed item's own metadata.
  Map<String, dynamic> toItemMetadata() => <String, dynamic>{
    ...metadata,
    'imported': true,
    'sourceFile': sourceFile,
    'sourceIndex': sourceIndex,
    if (sourceFields.isNotEmpty)
      'sourceFields': Map<String, String>.from(sourceFields),
  };

  /// Normalizes a `sourceFields` map stored in item metadata. JSON metadata can
  /// arrive with dynamic keys/values after persistence or remote sync.
  static Map<String, String> sourceFieldsFromMetadata(
    Map<dynamic, dynamic> metadata,
  ) {
    final raw = metadata['sourceFields'];
    if (raw is! Map) return const {};
    final result = <String, String>{};
    raw.forEach((key, value) {
      final source = key?.toString().trim() ?? '';
      final semantic = value?.toString().trim() ?? '';
      if (source.isNotEmpty && semantic.isNotEmpty) {
        result[source] = semantic;
      }
    });
    return Map<String, String>.unmodifiable(result);
  }
}

/// Outcome of registering one record with [ImportQueue.submit].
enum ImportSubmitOutcome {
  /// A new entry was registered and scheduled for execution.
  scheduled,

  /// An active or already-succeeded entry was reused; no new run was started.
  duplicate,

  /// A retained failed/cancelled entry was reset and requeued.
  retried,
}

/// A bounded, sequential-by-default queue for batch import records.
///
/// Unlike [TaskQueue] (AI organization / embedding jobs), import entries are
/// data records that need per-item failure detail, provenance metadata and
/// duplicate suppression by canonical URL. The queue owns no persistence; the
/// repository write is supplied by the caller through the submitted task.
///
/// States are retained in memory only: a fresh app start begins an empty
/// queue, and already-persisted items in the local library are not replayed.
class ImportQueue {
  ImportQueue({this.maxConcurrency = 1}) : assert(maxConcurrency >= 1);

  /// Maximum number of entries awaited at the same time. Imports default to a
  /// single worker so local SQLite writes stay ordered.
  final int maxConcurrency;

  /// Invoked after enqueue, completion, failure or cancellation so an observer
  /// can refresh its UI. No-op by default.
  void Function()? onChanged;

  /// Cooperative cancellation consulted before each waiting entry is started.
  ///
  /// When it returns true, every still-pending entry is cancelled and the
  /// queue stops draining; the entry currently running is allowed to finish
  /// because a SQLite write cannot be interrupted mid-flight. The predicate is
  /// cleared by the caller once a batch ends, so it never affects a later
  /// submission.
  bool Function()? shouldCancel;

  final List<ImportEntry> _pending = [];
  final List<ImportEntry> _running = [];
  final List<ImportEntry> _failedEntries = [];
  final Map<String, ImportEntry> _byId = {};
  final Map<String, Future<void> Function(ImportEntry entry)> _tasks = {};

  int _succeeded = 0;
  int _failed = 0;
  int _cancelled = 0;
  Completer<void>? _idleCompleter;

  int get pendingCount => _pending.length;
  int get runningCount => _running.length;
  int get succeededCount => _succeeded;
  int get failedCount => _failed;
  int get cancelledCount => _cancelled;
  int get totalCount => _byId.length;

  /// Entries that have reached a terminal state (success, failure, cancelled).
  int get doneCount => _succeeded + _failed + _cancelled;

  /// Fraction of terminal entries; 0 when the queue has no entries.
  double get progress => totalCount == 0 ? 0 : doneCount / totalCount;

  bool get isIdle => _pending.isEmpty && _running.isEmpty;

  /// Retained entries that failed after their submitted task threw; see
  /// [retryFailed] and [clearFailed].
  List<ImportEntry> get failedEntries => List.unmodifiable(_failedEntries);

  /// Entries still waiting in the pending queue, in FIFO order. Running
  /// entries cannot be interrupted and are not exposed here for cancellation.
  List<ImportEntry> get pendingEntries => List.unmodifiable(_pending);

  ImportEntry? entryFor(String id) => _byId[id];

  /// Readable retained error for a failed entry, or null when there is none.
  String? failureMessageFor(String id) {
    final entry = _byId[id];
    final error = entry?.error?.trim();
    return (entry != null &&
            entry.isFailed &&
            error != null &&
            error.isNotEmpty)
        ? error
        : null;
  }

  /// Submits an import record under its canonical URL.
  ///
  /// Duplicate suppression: an entry with the same [ImportEntry.canonicalUrl]
  /// that is pending, running or already succeeded returns the existing entry
  /// and does not schedule a second task. A retained failed entry is reused
  /// and requeued for another attempt. Returns the registered entry and an
  /// [ImportSubmitOutcome] describing whether a fresh run was scheduled.
  Future<(ImportEntry, ImportSubmitOutcome)> submit({
    required String canonicalUrl,
    String? title,
    required String sourceFile,
    required int sourceIndex,
    Map<String, String> sourceFields = const {},
    Map<String, dynamic> metadata = const {},
    required Future<void> Function(ImportEntry entry) task,
  }) async {
    final existing = _byId[canonicalUrl];
    if (existing != null) {
      final active =
          existing.status == ImportEntryStatus.pending ||
          existing.status == ImportEntryStatus.running;
      if (active || existing.status == ImportEntryStatus.succeeded) {
        return (existing, ImportSubmitOutcome.duplicate);
      }
      // Retry a retained failure or a cancelled entry on this resubmission.
      _resetForRun(existing);
      _tasks[canonicalUrl] = task;
      _pending.add(existing);
      _pump();
      return (existing, ImportSubmitOutcome.retried);
    }

    final entry = ImportEntry(
      id: canonicalUrl,
      canonicalUrl: canonicalUrl,
      title: title,
      sourceFile: sourceFile,
      sourceIndex: sourceIndex,
      sourceFields: sourceFields,
      metadata: metadata,
    );
    _byId[canonicalUrl] = entry;
    _tasks[canonicalUrl] = task;
    _pending.add(entry);
    _pump();
    return (entry, ImportSubmitOutcome.scheduled);
  }

  /// Moves pending entries onto a worker up to [maxConcurrency].
  void _pump() {
    while (_running.length < maxConcurrency && _pending.isNotEmpty) {
      // A batch-level cancel is cooperative: the running write is allowed to
      // settle, but rows still waiting are cancelled before they start.
      if (shouldCancel?.call() ?? false) {
        cancelPending();
        break;
      }
      final entry = _pending.removeAt(0);
      _running.add(entry);
      unawaited(_run(entry));
    }
    _notify();
  }

  Future<void> _run(ImportEntry entry) async {
    entry.status = ImportEntryStatus.running;
    _notify();
    final task = _tasks[entry.id];
    try {
      await task!(entry);
      entry.status = ImportEntryStatus.succeeded;
      entry.error = null;
      entry.failedAt = null;
      _running.remove(entry);
      _succeeded++;
    } catch (error) {
      entry.attempts++;
      entry.status = ImportEntryStatus.failed;
      entry.error = error.toString().trim();
      entry.failedAt = DateTime.now().toUtc();
      _running.remove(entry);
      _failedEntries.add(entry);
      _failed++;
    }
    _notify();
    _pump();
  }

  void _resetForRun(ImportEntry entry) {
    final retained = _failedEntries.indexOf(entry);
    if (retained >= 0) _failedEntries.removeAt(retained);
    if (_failed > 0 && entry.isFailed) _failed--;
    entry.status = ImportEntryStatus.pending;
    entry.error = null;
    entry.failedAt = null;
    entry.attempts = 0;
  }

  /// Cancels an entry still waiting in the pending queue. A running entry
  /// cannot be interrupted; an unknown or active id returns false. The entry's
  /// id is released so it can be resubmitted later.
  bool cancel(String id) {
    final index = _pending.indexWhere((e) => e.id == id);
    if (index < 0) return false;
    final entry = _pending.removeAt(index);
    entry.status = ImportEntryStatus.cancelled;
    entry.error = null;
    _byId.remove(id);
    _tasks.remove(id);
    _cancelled++;
    _notify();
    return true;
  }

  /// Cancels every pending entry; running entries finish. Returns the count
  /// cancelled.
  int cancelPending() {
    if (_pending.isEmpty) return 0;
    final cancelled = _pending.length;
    for (final entry in _pending) {
      entry.status = ImportEntryStatus.cancelled;
      _byId.remove(entry.id);
      _tasks.remove(entry.id);
    }
    _pending.clear();
    _cancelled += cancelled;
    _notify();
    return cancelled;
  }

  /// Re-queues every retained failed entry under a fresh run. Returns the
  /// number of entries requeued.
  int retryFailed() {
    if (_failedEntries.isEmpty) return 0;
    final entries = List<ImportEntry>.of(_failedEntries);
    for (final entry in entries) {
      _resetForRun(entry);
      _pending.add(entry);
    }
    _notify();
    _pump();
    return entries.length;
  }

  /// Drops a retained failed entry without requeuing it. True when removed.
  bool clearFailed(String id) {
    final index = _failedEntries.indexWhere((e) => e.id == id);
    if (index < 0) return false;
    final entry = _failedEntries.removeAt(index);
    _byId.remove(id);
    _tasks.remove(id);
    if (_failed > 0) _failed--;
    entry.status = ImportEntryStatus.cancelled;
    _notify();
    return true;
  }

  /// Drops every retained failed entry without requeuing them.
  void clearAllFailed() {
    for (final entry in _failedEntries) {
      _byId.remove(entry.id);
      _tasks.remove(entry.id);
    }
    _failedEntries.clear();
    _failed = 0;
    _notify();
  }

  /// Completes when no entry is pending or running. Safe to call when idle.
  Future<void> drain() {
    if (isIdle) return Future<void>.value();
    final completer = Completer<void>();
    _idleCompleter = completer;
    return completer.future;
  }

  void _notify() {
    onChanged?.call();
    if (isIdle && _idleCompleter != null) {
      final completer = _idleCompleter!;
      _idleCompleter = null;
      if (!completer.isCompleted) completer.complete();
    }
  }
}
