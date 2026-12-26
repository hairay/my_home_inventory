import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/shell/app_shell.dart';
import 'package:my_home_inventory/features/camera_capture/presentation/capture_page.dart';
import 'package:my_home_inventory/features/home/presentation/home_page.dart';
import 'package:my_home_inventory/features/items/presentation/item_detail_page.dart';
import 'package:my_home_inventory/features/search/presentation/search_page.dart';
import 'package:my_home_inventory/features/settings/presentation/backup_page.dart';
import 'package:my_home_inventory/features/settings/presentation/export_import_page.dart';
import 'package:my_home_inventory/features/settings/presentation/field_visibility_page.dart';
import 'package:my_home_inventory/features/settings/presentation/reminder_settings_page.dart';
import 'package:my_home_inventory/features/settings/presentation/settings_page.dart';
import 'package:my_home_inventory/features/spaces/presentation/container_page.dart';
import 'package:my_home_inventory/features/spaces/presentation/spaces_page.dart';
import 'package:my_home_inventory/features/tags/presentation/tag_settings_page.dart';
import 'package:my_home_inventory/features/trash/presentation/trash_page.dart';

/// App 導航路由表。
///
/// 底部 4 分頁以 [StatefulShellRoute.indexedStack] 各自維護獨立的導航堆疊
/// （切換分頁不會丟失狀態）；`/capture` 等子頁位於根 Navigator，
/// 以全螢幕頁面推入。
///
/// 未知路由經 [GoRouter.onException] 重新導回 `/home`。
final routerProvider = Provider<GoRouter>((ref) {
  final GoRouter router = GoRouter(
    initialLocation: '/home',
    onException: (BuildContext context, GoRouterState state, GoRouter router) {
      // 未知路由一律回到首頁。
      router.go('/home');
    },
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder:
            (
              BuildContext context,
              GoRouterState state,
              StatefulNavigationShell navigationShell,
            ) {
              return AppShell(navigationShell: navigationShell);
            },
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/home',
                builder: (BuildContext context, GoRouterState state) =>
                    const HomePage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/spaces',
                builder: (BuildContext context, GoRouterState state) =>
                    const SpacesPage(),
                // M3：容器內容頁為空間總覽的子路由（branch 內堆疊）——
                // 保留底部殼層與分頁狀態、AppBar 返回鍵可回上一層；
                // 麵包屑 `context.go('/spaces/<id>')` 使 branch 堆疊為
                // [總覽, 容器]。
                routes: <RouteBase>[
                  GoRoute(
                    path: ':nodeId',
                    builder: (BuildContext context, GoRouterState state) =>
                        ContainerPage(nodeId: state.pathParameters['nodeId']!),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/search',
                builder: (BuildContext context, GoRouterState state) =>
                    const SearchPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/settings',
                builder: (BuildContext context, GoRouterState state) =>
                    const SettingsPage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/items/:itemId',
        builder: (BuildContext context, GoRouterState state) =>
            ItemDetailPage(itemId: state.pathParameters['itemId']!),
      ),
      GoRoute(
        path: '/capture',
        builder: (BuildContext context, GoRouterState state) =>
            const CapturePage(),
      ),
      GoRoute(
        path: '/settings/backup',
        builder: (BuildContext context, GoRouterState state) =>
            const BackupPage(),
      ),
      GoRoute(
        path: '/settings/export',
        builder: (BuildContext context, GoRouterState state) =>
            const ExportImportPage(),
      ),
      GoRoute(
        path: '/settings/reminders',
        builder: (BuildContext context, GoRouterState state) =>
            const ReminderSettingsPage(),
      ),
      GoRoute(
        path: '/settings/fields',
        builder: (BuildContext context, GoRouterState state) =>
            const FieldVisibilityPage(),
      ),
      GoRoute(
        path: '/settings/tags',
        builder: (BuildContext context, GoRouterState state) =>
            const TagSettingsPage(),
      ),
      GoRoute(
        path: '/settings/trash',
        builder: (BuildContext context, GoRouterState state) =>
            const TrashPage(),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
