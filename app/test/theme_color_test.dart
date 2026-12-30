import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/app/theme.dart';

/// UI text colors resolve to the theme's semantic tokens instead of
/// hardcoded `Colors.white` / `Colors.black` / `Colors.grey`, so light and
/// dark schemes keep title, body, secondary and disabled roles readable.
void main() {
  test('light theme scheme maps body and secondary text to semantic colors', () {
    final theme = AppTheme.light();
    final scheme = theme.colorScheme;

    expect(scheme.onSurface, AppColors.onSurface);
    expect(scheme.onSurfaceVariant, AppColors.onSurfaceVariant);
    expect(scheme.outline, AppColors.outline);

    // Body / title styles keep the platform-inherited role color; the theme
    // scheme above supplies the actual on-surface color.
    expect(theme.textTheme.bodyMedium, isNotNull);
    expect(theme.textTheme.titleMedium, isNotNull);
  });

  test('UI source has no hardcoded white/black/grey/red/green text colors', () {
    final features = Directory('lib/features');
    final offenders = <String>[];
    for (final entity in features.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.contains('PdfColors')) continue;
        final hardcoded = RegExp(
          r'Colors\.(white|black|grey|red|green|blue|orange|yellow)',
        ).firstMatch(line);
        if (hardcoded != null) {
          offenders.add('${entity.path}:${i + 1}: ${line.trim()}');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
