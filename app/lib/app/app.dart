import 'package:material_ui/material_ui.dart';
import 'router.dart';
import 'theme.dart';
import '../state/clip_store.dart';

class PickClipApp extends StatelessWidget {
  const PickClipApp({super.key, required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'PickClip · 拾集',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: buildRouter(store),
    );
  }
}
