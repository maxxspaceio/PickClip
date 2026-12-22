import 'package:go_router/go_router.dart';
import '../features/capture/capture_page.dart';
import '../features/collections/collections_page.dart';
import '../features/detail/item_detail_page.dart';
import '../features/home/home_page.dart';
import '../features/search/search_page.dart';
import '../features/sync/sync_export_page.dart';
import '../features/settings/settings_page.dart';
import '../features/tags/tags_page.dart';
import '../state/clip_store.dart';

GoRouter buildRouter(ClipStore store) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => HomePage(store: store),
      ),
      GoRoute(
        path: '/capture',
        builder: (context, state) => CapturePage(store: store),
      ),
      GoRoute(
        path: '/search',
        builder: (context, state) => SearchPage(store: store),
      ),
      GoRoute(
        path: '/item/:id',
        builder: (context, state) => ItemDetailPage(
          store: store,
          itemId: state.pathParameters['id']!,
        ),
      ),
      GoRoute(
        path: '/tags',
        builder: (context, state) => TagsPage(store: store),
      ),
      GoRoute(
        path: '/collections',
        builder: (context, state) => CollectionsPage(store: store),
      ),
      GoRoute(
        path: '/sync-export',
        builder: (context, state) => SyncExportPage(store: store),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => SettingsPage(store: store),
      ),
    ],
  );
}
