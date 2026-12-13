import 'package:flutter/material.dart';
import 'app/app.dart';
import 'data/remote/supabase_client.dart';
import 'state/clip_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SupabaseClientHolder.init();

  final store = ClipStore();
  await store.load();

  runApp(WeaveclipApp(store: store));
}
