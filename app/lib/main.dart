import 'package:material_ui/material_ui.dart';
import 'app/app.dart';
import 'data/remote/supabase_client.dart';
import 'services/library/library_view_preferences.dart';
import 'services/link_preview/link_fetcher.dart';
import 'services/share/share_bridge.dart';
import 'state/clip_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SupabaseClientHolder.init();

  final store = ClipStore(
    fetcher: HttpLinkFetcher(),
    viewPreferences: SharedPreferencesLibraryViewPreferences(),
  );
  await store.hydrateViewPreferences();
  await store.load();
  // Wire OS share sheet / Intent forwarding (Android + iOS). No-op on
  // platforms without a native plugin implementation.
  await store.attachShareBridge(ShareBridge());

  runApp(PickClipApp(store: store));
}
