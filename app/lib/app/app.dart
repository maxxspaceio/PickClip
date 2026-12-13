import 'package:flutter/material.dart';
import 'router.dart';
import 'theme.dart';
import '../state/clip_store.dart';

class WeaveclipApp extends StatelessWidget {
  const WeaveclipApp({super.key, required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Weaveclip · 织藏',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: buildRouter(store),
    );
  }
}
