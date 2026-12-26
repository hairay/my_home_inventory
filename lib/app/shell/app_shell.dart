import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// Breakpoint separating mobile bottom bar from desktop NavigationRail shell
/// (PRD v1.3 TC-PLAT-01).
const double kDesktopBreakpoint = 1024.0;

class _OpenSearchIntent extends Intent {
  const _OpenSearchIntent();
}

/// App 底部殼：4 個分頁目的（首頁／空間／搜尋／設定，2 + 2）＋
/// 中央浮動相機鍵。
///
/// 分頁狀態由 [StatefulShellRoute.indexedStack] 保留：切走再切回不會重建
/// 分頁內容；[StatefulNavigationShell.goBranch] 搭配
/// `initialLocation: index == currentIndex` 讓「點擊目前分頁」回到該分頁
/// 的根路由。
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  /// 由 `StatefulShellRoute.indexedStack` 的 builder 傳入。
  final StatefulNavigationShell navigationShell;

  void _onDestinationTapped(int index) {
    navigationShell.goBranch(
      index,
      initialLocation: index == navigationShell.currentIndex,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDesktop =
        MediaQuery.sizeOf(context).width > kDesktopBreakpoint;
    if (isDesktop) {
      return Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _OpenSearchIntent(),
          SingleActivator(LogicalKeyboardKey.keyK, meta: true):
              _OpenSearchIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _OpenSearchIntent: CallbackAction<_OpenSearchIntent>(
              onInvoke: (_OpenSearchIntent _) {
                _onDestinationTapped(2);
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              body: Row(
                children: <Widget>[
                  NavigationRail(
                    key: const Key('shell_desktop_rail'),
                    selectedIndex: navigationShell.currentIndex,
                    onDestinationSelected: _onDestinationTapped,
                    labelType: NavigationRailLabelType.all,
                    leading: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: FloatingActionButton(
                        key: const Key('shell_capture_fab'),
                        onPressed: () => context.push('/capture'),
                        tooltip: '相機建檔',
                        child: const Icon(Icons.photo_camera_outlined),
                      ),
                    ),
                    destinations: const <NavigationRailDestination>[
                      NavigationRailDestination(
                        icon: Icon(Icons.home_outlined),
                        label: Text('首頁'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.inventory_2_outlined),
                        label: Text('空間'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.search_outlined),
                        label: Text('搜尋'),
                      ),
                      NavigationRailDestination(
                        icon: Icon(Icons.settings_outlined),
                        label: Text('設定'),
                      ),
                    ],
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: navigationShell),
                  const VerticalDivider(width: 1),
                  const _DesktopQuickPanel(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: navigationShell,
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      floatingActionButton: FloatingActionButton(
        key: const Key('shell_capture_fab'),
        onPressed: () => context.push('/capture'),
        tooltip: '相機建檔',
        child: const Icon(Icons.photo_camera_outlined),
      ),
      bottomNavigationBar: BottomAppBar(
        shape: const CircularNotchedRectangle(),
        notchMargin: 8,
        height: 72,
        // M3 預設 padding 為 vertical 12／horizontal 16，改由
        // _ShellDestination 自行控制內距。
        padding: EdgeInsets.zero,
        child: Row(
          children: <Widget>[
            Expanded(
              child: _ShellDestination(
                index: 0,
                icon: Icons.home_outlined,
                label: '首頁',
                navigationShell: navigationShell,
                onTap: _onDestinationTapped,
              ),
            ),
            Expanded(
              child: _ShellDestination(
                index: 1,
                icon: Icons.inventory_2_outlined,
                label: '空間',
                navigationShell: navigationShell,
                onTap: _onDestinationTapped,
              ),
            ),
            // 中央保留 FAB 缺口空位。
            const SizedBox(width: 72),
            Expanded(
              child: _ShellDestination(
                index: 2,
                icon: Icons.search_outlined,
                label: '搜尋',
                navigationShell: navigationShell,
                onTap: _onDestinationTapped,
              ),
            ),
            Expanded(
              child: _ShellDestination(
                index: 3,
                icon: Icons.settings_outlined,
                label: '設定',
                navigationShell: navigationShell,
                onTap: _onDestinationTapped,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Right-hand quick panel for wide desktop viewports (> 1024px).
class _DesktopQuickPanel extends StatelessWidget {
  const _DesktopQuickPanel();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return SizedBox(
      key: const Key('shell_desktop_sidebar'),
      width: 260,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('快速操作', style: textTheme.titleSmall),
            const SizedBox(height: 12),
            const ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.keyboard_outlined, size: 18),
              title: Text('Ctrl / Cmd + K'),
              subtitle: Text('切換至全域搜尋'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 底部分頁按鈕：圖示 + 標籤，選取狀態取自
/// [StatefulNavigationShell.currentIndex]。
class _ShellDestination extends StatelessWidget {
  const _ShellDestination({
    required this.index,
    required this.icon,
    required this.label,
    required this.navigationShell,
    required this.onTap,
  });

  final int index;
  final IconData icon;
  final String label;
  final StatefulNavigationShell navigationShell;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final bool selected = navigationShell.currentIndex == index;
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Semantics(
      // 自行宣告語意，避免 Tooltip／InkWell 各自朗讀造成雙重播報。
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: InkWell(
          key: Key('shell_tab_$index'),
          onTap: () => onTap(index),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  icon,
                  size: 24,
                  color: selected ? colors.primary : colors.onSurfaceVariant,
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
