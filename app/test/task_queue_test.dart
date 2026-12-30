import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/background/task_queue.dart';

void main() {
  test('jobs run to completion and report succeeded count', () async {
    final queue = TaskQueue(maxConcurrency: 2, maxRetries: 0);
    var ran = 0;

    await Future.wait([
      queue.submit('a', () async => ran++),
      queue.submit('b', () async => ran++),
    ]);

    expect(ran, 2);
    expect(queue.succeededCount, 2);
    expect(queue.failedCount, 0);
    expect(queue.isIdle, isTrue);
  });

  test(
    'concurrency limit keeps extra jobs pending until a slot frees',
    () async {
      final gate = Completer<void>();
      final queue = TaskQueue(maxConcurrency: 1, maxRetries: 0);

      final first = queue.submit('a', () => gate.future);
      await Future.delayed(Duration.zero);
      expect(queue.activeCount, 1);
      expect(queue.pendingCount, 0);

      final second = queue.submit('b', () async {});
      await Future.delayed(Duration.zero);
      expect(queue.pendingCount, 1);
      expect(queue.activeCount, 1);

      gate.complete();
      await first;
      await second;
      expect(queue.isIdle, isTrue);
    },
  );

  test(
    'retry succeeds after transient failures within the retry budget',
    () async {
      var calls = 0;
      final queue = TaskQueue(
        maxConcurrency: 1,
        maxRetries: 2,
        retryDelay: Duration.zero,
      );

      await queue.submit('x', () async {
        calls++;
        if (calls <= 2) throw StateError('transient');
      });

      expect(calls, 3);
      expect(queue.succeededCount, 1);
      expect(queue.failedCount, 0);
    },
  );

  test('active retry reports its attempt count and retrying state', () async {
    final gate = Completer<void>();
    var calls = 0;
    final queue = TaskQueue(
      maxConcurrency: 1,
      maxRetries: 1,
      retryDelay: Duration.zero,
    );

    final future = queue.submit('g', () async {
      calls++;
      if (calls == 1) throw StateError('transient');
      return gate.future;
    });

    // Let the second attempt start and block on the gate before asserting.
    await Future.delayed(const Duration(milliseconds: 5));
    expect(queue.activeCount, 1);
    expect(queue.retryingCount, 1);
    expect(queue.attemptsFor('g'), 1);
    expect(queue.attemptsFor('missing'), 0);

    gate.complete();
    await future;

    expect(queue.succeededCount, 1);
    expect(queue.retryingCount, 0);
    // The settled job record is dropped, so its attempt count no longer reads.
    expect(queue.attemptsFor('g'), 0);
    expect(queue.isIdle, isTrue);
  });

  test(
    'final failure exhausts the retry budget and reports the error',
    () async {
      var calls = 0;
      final queue = TaskQueue(
        maxConcurrency: 1,
        maxRetries: 1,
        retryDelay: Duration.zero,
      );

      await expectLater(
        queue.submit('y', () async {
          calls++;
          throw Exception('permanent');
        }),
        throwsException,
      );

      expect(calls, 2);
      expect(queue.succeededCount, 0);
      expect(queue.failedCount, 1);
      expect(queue.isIdle, isTrue);
    },
  );

  test(
    'a permanently failed job does not block later independent jobs',
    () async {
      final queue = TaskQueue(
        maxConcurrency: 1,
        maxRetries: 0,
        retryDelay: Duration.zero,
      );

      await expectLater(
        queue.submit('bad', () async => throw Exception('boom')),
        throwsException,
      );
      expect(queue.failedCount, 1);
      expect(queue.isIdle, isTrue);

      var laterRan = false;
      await queue.submit('good', () async {
        laterRan = true;
      });

      expect(laterRan, isTrue);
      expect(queue.succeededCount, 1);
      expect(queue.failedJobIds, ['bad']);
    },
  );

  test('duplicate job ids are not enqueued twice', () async {
    final gate = Completer<void>();
    final queue = TaskQueue(maxConcurrency: 1, maxRetries: 0);

    final first = queue.submit('dup', () => gate.future);
    final second = queue.submit('dup', () async {});
    await Future.delayed(Duration.zero);

    expect(queue.activeCount, 1);
    expect(queue.pendingCount, 0);

    gate.complete();
    await first;
    await second;
    expect(queue.isIdle, isTrue);
  });

  test('backoff scales the base delay and respects the optional cap', () {
    final queue = TaskQueue(
      maxConcurrency: 1,
      maxRetries: 3,
      retryDelay: const Duration(milliseconds: 100),
      backoffFactor: 2,
      maxRetryDelay: const Duration(milliseconds: 250),
    );

    expect(queue.retryDelayForAttempt(0), const Duration(milliseconds: 100));
    expect(queue.retryDelayForAttempt(1), const Duration(milliseconds: 200));
    expect(queue.retryDelayForAttempt(2), const Duration(milliseconds: 250));
    expect(queue.retryDelayForAttempt(3), const Duration(milliseconds: 250));
  });

  test(
    'active count never exceeds the concurrency quota under a burst',
    () async {
      final gate = Completer<void>();
      final queue = TaskQueue(maxConcurrency: 2, maxRetries: 0);
      var maxActive = 0;
      queue.onChanged = () {
        maxActive = math.max(maxActive, queue.activeCount);
      };

      final futures = List.generate(
        6,
        (i) => queue.submit('j$i', () => gate.future),
      );
      await Future.delayed(Duration.zero);

      expect(queue.activeCount, 2);
      expect(queue.pendingCount, 4);
      expect(maxActive, 2);

      gate.complete();
      await Future.wait(futures);
      expect(queue.isIdle, isTrue);
    },
  );

  test(
    'retryFailed requeues a failed job and succeeds on the fresh run',
    () async {
      var calls = 0;
      final queue = TaskQueue(
        maxConcurrency: 1,
        maxRetries: 0,
        retryDelay: Duration.zero,
      );

      final firstRun = queue.submit('r', () async {
        calls++;
        if (calls == 1) throw Exception('boom');
      });
      await expectLater(firstRun, throwsException);
      expect(queue.failedCount, 1);
      expect(queue.failedJobIds, ['r']);

      final requeued = await queue.retryFailed();
      expect(requeued, 1);
      expect(queue.failedJobIds, isEmpty);

      await Future.delayed(Duration.zero);
      expect(calls, 2);
      expect(queue.succeededCount, 1);
      expect(queue.failedCount, 0);
      expect(queue.isIdle, isTrue);
    },
  );

  test(
    'cancel removes a pending job and completes with a cancellation error',
    () async {
      final gate = Completer<void>();
      final queue = TaskQueue(maxConcurrency: 1, maxRetries: 0);

      final active = queue.submit('a', () => gate.future);
      await Future.delayed(Duration.zero);
      expect(queue.activeCount, 1);

      final pending = queue.submit('b', () async {});
      await Future.delayed(Duration.zero);
      expect(queue.pendingCount, 1);

      expect(queue.cancel('b'), isTrue);
      expect(queue.pendingCount, 0);
      await expectLater(pending, throwsA(isA<TaskCancelledException>()));

      // The released id can be resubmitted once a slot frees.
      gate.complete();
      await active;
      final resubmitted = queue.submit('b', () async {});
      await resubmitted;
      expect(queue.isIdle, isTrue);
    },
  );

  test('pending and active job ids expose FIFO and start order', () async {
    final gate = Completer<void>();
    final queue = TaskQueue(maxConcurrency: 1, maxRetries: 0);

    final active = queue.submit('a', () => gate.future);
    final pendingB = queue.submit('b', () async {});
    final pendingC = queue.submit('c', () async {});
    await Future.delayed(Duration.zero);

    expect(queue.activeJobIds, ['a']);
    expect(queue.pendingJobIds, ['b', 'c']);

    expect(queue.cancel('b'), isTrue);
    expect(queue.pendingJobIds, ['c']);
    await expectLater(pendingB, throwsA(isA<TaskCancelledException>()));

    gate.complete();
    await active;
    await pendingC;
    expect(queue.activeJobIds, isEmpty);
    expect(queue.pendingJobIds, isEmpty);
  });

  test(
    'cancel does not interrupt an active job and rejects unknown ids',
    () async {
      final gate = Completer<void>();
      final queue = TaskQueue(maxConcurrency: 1, maxRetries: 0);

      final active = queue.submit('a', () => gate.future);
      await Future.delayed(Duration.zero);

      expect(queue.cancel('a'), isFalse);
      expect(queue.cancel('missing'), isFalse);
      expect(queue.activeCount, 1);

      gate.complete();
      await active;
      expect(queue.isIdle, isTrue);
    },
  );

  test(
    'cancelPending releases all waiting jobs and leaves active jobs running',
    () async {
      final gate = Completer<void>();
      final queue = TaskQueue(maxConcurrency: 1, maxRetries: 0);

      final active = queue.submit('a', () => gate.future);
      final pendingB = queue.submit('b', () async {});
      final pendingC = queue.submit('c', () async {});
      await Future.delayed(Duration.zero);

      expect(queue.activeCount, 1);
      expect(queue.pendingCount, 2);

      expect(queue.cancelPending(), 2);
      expect(queue.pendingCount, 0);
      expect(queue.activeCount, 1);
      await expectLater(pendingB, throwsA(isA<TaskCancelledException>()));
      await expectLater(pendingC, throwsA(isA<TaskCancelledException>()));

      gate.complete();
      await active;
      expect(queue.isIdle, isTrue);
      expect(queue.cancelPending(), 0);
    },
  );

  test('retains the last failure error and clears it when requeued', () async {
    var calls = 0;
    final queue = TaskQueue(
      maxConcurrency: 1,
      maxRetries: 0,
      retryDelay: Duration.zero,
    );

    await expectLater(
      queue.submit('f', () async {
        calls++;
        if (calls == 1) throw FormatException('bad payload');
      }),
      throwsA(isA<FormatException>()),
    );

    expect(queue.failureErrorFor('f'), isA<FormatException>());
    expect(queue.failureMessageFor('f'), contains('bad payload'));
    expect(queue.failureMessageFor('missing'), isNull);

    final requeued = await queue.retryFailed();
    expect(requeued, 1);
    await Future.delayed(Duration.zero);

    expect(queue.failureErrorFor('f'), isNull);
    expect(queue.failureMessageFor('f'), isNull);
    expect(queue.succeededCount, 1);
    expect(queue.isIdle, isTrue);
  });

  test('clearFailed removes a retained job and its error record', () async {
    final queue = TaskQueue(
      maxConcurrency: 1,
      maxRetries: 0,
      retryDelay: Duration.zero,
    );
    await expectLater(
      queue.submit('drop', () async => throw FormatException('permanent')),
      throwsA(isA<FormatException>()),
    );
    expect(queue.failedCount, 1);
    expect(queue.failedJobIds, ['drop']);
    expect(queue.failureMessageFor('drop'), contains('permanent'));

    expect(queue.clearFailed('drop'), isTrue);
    expect(queue.failedCount, 0);
    expect(queue.failedJobIds, isEmpty);
    expect(queue.failureErrorFor('drop'), isNull);
    expect(queue.clearFailed('drop'), isFalse);
  });

  test(
    'clearAllFailed empties retained failures and resets the counter',
    () async {
      final queue = TaskQueue(
        maxConcurrency: 1,
        maxRetries: 0,
        retryDelay: Duration.zero,
      );
      for (final id in ['a', 'b']) {
        await expectLater(
          queue.submit(id, () async => throw Exception('boom-$id')),
          throwsException,
        );
      }
      expect(queue.failedCount, 2);

      queue.clearAllFailed();
      expect(queue.failedCount, 0);
      expect(queue.failedJobIds, isEmpty);
      expect(queue.failureMessageFor('a'), isNull);
      expect(queue.failureMessageFor('b'), isNull);
    },
  );
}
