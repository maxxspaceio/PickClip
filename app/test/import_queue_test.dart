import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/import_export/import_queue.dart';

void main() {
  group('ImportQueue lifecycle', () {
    test(
      'submits a record and marks it succeeded after the task settles',
      () async {
        final queue = ImportQueue();
        var runs = 0;

        final (entry, outcome) = await queue.submit(
          canonicalUrl: 'https://example.com/a',
          title: 'A',
          sourceFile: 'bookmarks.csv',
          sourceIndex: 0,
          task: (_) async => runs++,
        );
        await queue.drain();

        expect(outcome, ImportSubmitOutcome.scheduled);
        expect(entry.status, ImportEntryStatus.succeeded);
        expect(runs, 1);
        expect(queue.succeededCount, 1);
        expect(queue.failedCount, 0);
        expect(queue.isIdle, isTrue);
        expect(queue.progress, 1);
      },
    );

    test('dedup by canonical URL schedules the task only once', () async {
      final queue = ImportQueue();
      var runs = 0;

      Future<void> task(ImportEntry _) async => runs++;
      final (first, outcome1) = await queue.submit(
        canonicalUrl: 'https://example.com/x',
        sourceFile: 'a.txt',
        sourceIndex: 0,
        task: task,
      );
      final (second, outcome2) = await queue.submit(
        canonicalUrl: 'https://example.com/x',
        sourceFile: 'b.txt',
        sourceIndex: 3,
        task: task,
      );
      await queue.drain();

      expect(outcome1, ImportSubmitOutcome.scheduled);
      expect(outcome2, ImportSubmitOutcome.duplicate);
      expect(second, same(first));
      expect(runs, 1);
      expect(queue.totalCount, 1);
    });

    test('a failing task is retained with per-item failure detail', () async {
      final queue = ImportQueue();
      final (entry, _) = await queue.submit(
        canonicalUrl: 'https://example.com/broken',
        title: 'Broken row',
        sourceFile: 'import.csv',
        sourceIndex: 4,
        sourceFields: const {'folder': 'collection'},
        task: (_) => throw StateError('write rejected'),
      );
      await queue.drain();

      expect(entry.status, ImportEntryStatus.failed);
      expect(entry.attempts, 1);
      expect(entry.sourceFile, 'import.csv');
      expect(entry.sourceIndex, 4);
      expect(entry.sourceFields['folder'], 'collection');
      expect(queue.failedCount, 1);
      expect(queue.failedEntries, contains(entry));
      expect(queue.failureMessageFor(entry.id), 'Bad state: write rejected');
    });

    test(
      'failed entries stay isolated: one failure does not stop the others',
      () async {
        final queue = ImportQueue();
        await queue.submit(
          canonicalUrl: 'https://example.com/good-1',
          sourceFile: 'a.txt',
          sourceIndex: 0,
          task: (_) async {},
        );
        await queue.submit(
          canonicalUrl: 'https://example.com/bad',
          sourceFile: 'a.txt',
          sourceIndex: 1,
          task: (_) => throw ArgumentError('bad row'),
        );
        await queue.submit(
          canonicalUrl: 'https://example.com/good-2',
          sourceFile: 'a.txt',
          sourceIndex: 2,
          task: (_) async {},
        );
        await queue.drain();

        expect(queue.succeededCount, 2);
        expect(queue.failedCount, 1);
        expect(queue.doneCount, 3);
      },
    );

    test(
      'retryFailed requeues retained failures and succeeds on the next run',
      () async {
        final queue = ImportQueue();
        var attempts = 0;
        Future<void> task(ImportEntry _) {
          attempts++;
          if (attempts == 1) throw StateError('transient');
          return Future.value();
        }

        final (entry, _) = await queue.submit(
          canonicalUrl: 'https://example.com/retry',
          sourceFile: 'a.txt',
          sourceIndex: 0,
          task: task,
        );
        await queue.drain();
        expect(entry.status, ImportEntryStatus.failed);
        expect(queue.failedCount, 1);

        final retried = queue.retryFailed();
        expect(retried, 1);
        await queue.drain();

        expect(entry.status, ImportEntryStatus.succeeded);
        expect(queue.succeededCount, 1);
        expect(queue.failedCount, 0);
        expect(queue.failedEntries, isEmpty);
      },
    );

    test(
      'cancel removes a pending entry; a running entry cannot be cancelled',
      () async {
        final queue = ImportQueue();
        final firstGate = Completer<void>();
        final (running, _) = await queue.submit(
          canonicalUrl: 'https://example.com/running',
          sourceFile: 'a.txt',
          sourceIndex: 0,
          task: (_) => firstGate.future,
        );
        final (pending, _) = await queue.submit(
          canonicalUrl: 'https://example.com/pending',
          sourceFile: 'a.txt',
          sourceIndex: 1,
          task: (_) async {},
        );

        expect(queue.cancel(running.id), isFalse);
        expect(queue.cancel('https://example.com/unknown'), isFalse);
        expect(queue.pendingCount, 1);
        expect(queue.pendingEntries, [pending]);
        expect(queue.cancel(pending.id), isTrue);
        expect(queue.pendingCount, 0);
        expect(queue.pendingEntries, isEmpty);

        firstGate.complete();
        await queue.drain();
        expect(running.status, ImportEntryStatus.succeeded);
      },
    );

    test('cancel leaves a retained failed entry untouched', () async {
      final queue = ImportQueue();
      final (entry, _) = await queue.submit(
        canonicalUrl: 'https://example.com/failed',
        sourceFile: 'a.txt',
        sourceIndex: 0,
        task: (_) => throw StateError('rejected'),
      );
      await queue.drain();

      expect(queue.cancel(entry.id), isFalse);
      expect(queue.failedEntries, contains(entry));
      expect(queue.failureMessageFor(entry.id), contains('rejected'));
    });

    test('cancelPending returns the number of waiting entries', () async {
      final queue = ImportQueue(maxConcurrency: 1);
      final gate = Completer<void>();
      await queue.submit(
        canonicalUrl: 'https://example.com/held',
        sourceFile: 'a.txt',
        sourceIndex: 0,
        task: (_) => gate.future,
      );
      await queue.submit(
        canonicalUrl: 'https://example.com/q1',
        sourceFile: 'a.txt',
        sourceIndex: 1,
        task: (_) async {},
      );
      await queue.submit(
        canonicalUrl: 'https://example.com/q2',
        sourceFile: 'a.txt',
        sourceIndex: 2,
        task: (_) async {},
      );

      expect(queue.cancelPending(), 2);
      gate.complete();
      await queue.drain();
    });

    test(
      'shouldCancel cancels waiting entries after the running entry settles',
      () async {
        final queue = ImportQueue(maxConcurrency: 1);
        final gate = Completer<void>();
        final (running, _) = await queue.submit(
          canonicalUrl: 'https://example.com/run',
          sourceFile: 'a.txt',
          sourceIndex: 0,
          task: (_) => gate.future,
        );
        final (waiting1, _) = await queue.submit(
          canonicalUrl: 'https://example.com/w1',
          sourceFile: 'a.txt',
          sourceIndex: 1,
          task: (_) async {},
        );
        final (waiting2, _) = await queue.submit(
          canonicalUrl: 'https://example.com/w2',
          sourceFile: 'a.txt',
          sourceIndex: 2,
          task: (_) async {},
        );

        // Request cancellation while the first write is in flight. The running
        // entry is allowed to finish; waiting rows are dropped before starting.
        queue.shouldCancel = () => true;
        gate.complete();
        await queue.drain();

        expect(running.status, ImportEntryStatus.succeeded);
        expect(waiting1.status, ImportEntryStatus.cancelled);
        expect(waiting2.status, ImportEntryStatus.cancelled);
        expect(queue.succeededCount, 1);
        expect(queue.cancelledCount, 2);
        expect(queue.pendingCount, 0);
        expect(queue.isIdle, isTrue);
      },
    );

    test(
      'shouldCancel false keeps draining; cleared predicate does not leak',
      () async {
        final queue = ImportQueue();
        queue.shouldCancel = () => false;
        final (first, _) = await queue.submit(
          canonicalUrl: 'https://example.com/ok',
          sourceFile: 'a.txt',
          sourceIndex: 0,
          task: (_) async {},
        );
        await queue.drain();
        expect(first.status, ImportEntryStatus.succeeded);

        queue.shouldCancel = null;
        final (later, outcome) = await queue.submit(
          canonicalUrl: 'https://example.com/later',
          sourceFile: 'b.txt',
          sourceIndex: 0,
          task: (_) async {},
        );
        await queue.drain();
        expect(later.status, ImportEntryStatus.succeeded);
        expect(outcome, ImportSubmitOutcome.scheduled);
      },
    );

    test('clearFailed drops a retained failure without requeuing it', () async {
      final queue = ImportQueue();
      final (entry, _) = await queue.submit(
        canonicalUrl: 'https://example.com/remove-me',
        sourceFile: 'a.txt',
        sourceIndex: 0,
        task: (_) => throw StateError('gone'),
      );
      await queue.drain();

      expect(queue.clearFailed(entry.id), isTrue);
      expect(queue.failedEntries, isEmpty);
      expect(queue.failureMessageFor(entry.id), isNull);
      expect(queue.clearFailed(entry.id), isFalse);
    });

    test('toItemMetadata carries provenance on top of caller metadata', () {
      final entry = ImportEntry(
        id: 'https://example.com/p',
        canonicalUrl: 'https://example.com/p',
        sourceFile: 'pocket.html',
        sourceIndex: 7,
        sourceFields: const {'folder': 'collection', 'tags': 'tag'},
        metadata: const {
          'sourceFormat': 'netscape-html',
          'tag': 'read',
          // Parsed metadata cannot override queue-level row provenance.
          'sourceFile': 'wrong.html',
          'sourceIndex': 99,
          'imported': false,
          'sourceFields': {'stale': 'stale'},
        },
      );

      final metadata = entry.toItemMetadata();
      expect(metadata['imported'], isTrue);
      expect(metadata['sourceFile'], 'pocket.html');
      expect(metadata['sourceIndex'], 7);
      expect(metadata['sourceFormat'], 'netscape-html');
      expect(metadata['tag'], 'read');
      expect(metadata['sourceFields'], {'folder': 'collection', 'tags': 'tag'});
    });

    test('sourceFieldsFromMetadata tolerates dynamic JSON maps', () {
      expect(
        ImportEntry.sourceFieldsFromMetadata(const {
          'sourceFields': {'网址': 'url', '': 'ignored', 'tags': ''},
        }),
        {'网址': 'url'},
      );
      expect(
        ImportEntry.sourceFieldsFromMetadata(const {'sourceFields': 'nope'}),
        isEmpty,
      );
    });
  });
}
