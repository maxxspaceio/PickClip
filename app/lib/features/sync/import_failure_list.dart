import 'package:material_ui/material_ui.dart';

import '../../state/clip_store.dart';

/// Per-file failure detail rows for a batch import result.
///
/// Shared by the sync/export screen and the settings import panel so both
/// surfaces show the same file-level error text instead of only file names.
class ImportFailureList extends StatelessWidget {
  const ImportFailureList({super.key, required this.result});

  final BatchImportResult result;

  @override
  Widget build(BuildContext context) {
    final failed = result.files.where((file) => !file.ok).toList();
    if (failed.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final file in failed)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${file.fileName} 导入失败：${file.error ?? '未知错误'}',
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
  }
}
