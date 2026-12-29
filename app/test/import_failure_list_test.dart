import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pickclip/features/sync/import_failure_list.dart';
import 'package:pickclip/state/clip_store.dart';

void main() {
  BatchImportResult makeResult({required bool withFailure}) {
    final files = [
      const BatchFileResult(
        fileName: 'good.csv',
        parsed: 2,
        added: 1,
        skippedDuplicates: 1,
      ),
      if (withFailure)
        const BatchFileResult(
          fileName: 'broken.json',
          parsed: 0,
          added: 0,
          skippedDuplicates: 0,
          error: 'FormatException: Unexpected character',
        ),
    ];
    return BatchImportResult(
      files: files,
      totalParsed: 2,
      totalAdded: 1,
      totalSkipped: 1,
      failedFiles: withFailure ? 1 : 0,
      cancelled: false,
    );
  }

  testWidgets('renders per-file error detail for failed imports', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ImportFailureList(result: makeResult(withFailure: true))),
      ),
    );

    expect(
      find.text('broken.json 导入失败：FormatException: Unexpected character'),
      findsOneWidget,
    );
    // Successful files do not appear in the failure list.
    expect(find.textContaining('good.csv'), findsNothing);
  });

  testWidgets('renders nothing when every file imported successfully',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ImportFailureList(result: makeResult(withFailure: false))),
      ),
    );

    expect(find.byType(ImportFailureList), findsOneWidget);
    expect(find.textContaining('导入失败'), findsNothing);
  });
}
