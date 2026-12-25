import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/router.dart';
import 'package:my_home_inventory/features/home/application/home_providers.dart';
import 'package:my_home_inventory/features/search/application/search_providers.dart'
    show searchResultsProvider;
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart'
    show lastMaintenanceProvider;

/// App 根元件：MaterialApp.router + zh-TW 本地化 + Material 3（teal seed）。
///
/// 本地化使用 material_ui 的 `GlobalMaterialLocalizations.delegates`，
/// 同時涵蓋 Material／Widgets／Cupertino 三組委派（Flutter 3.47 起此三類
/// 由 material_ui／cupertino_ui 提供，flutter_localizations 內同名類別已
/// 標記 deprecated）。
///
/// 另以 [AppLifecycleListener] 監聽回前景事件：App 跨午夜仍存活時
/// `todayProvider` 的「今天」已過期，回前景即重新計算（連帶重建
/// `dueLotCardsProvider`）並刷新 `lowStockItemsProvider`，使待辦卡片
/// 分類與「明天再提醒」以新的日期推算（`snoozeTomorrow` 經
/// `ref.read(todayProvider)` 取得新值）。
///
/// 啟動時另於背景自動執行一次資料清理（`lastMaintenanceProvider`，
/// DATABASE_DESIGN.md §4.3）：不阻塞 UI，失敗只上報不崩潰。
final class MyHomeInventoryApp extends ConsumerStatefulWidget {
  const MyHomeInventoryApp({super.key});

  @override
  ConsumerState<MyHomeInventoryApp> createState() => _MyHomeInventoryAppState();
}

final class _MyHomeInventoryAppState extends ConsumerState<MyHomeInventoryApp> {
  /// 生命週期監聽器（initState 建立、dispose 釋放）。
  AppLifecycleListener? _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _onResumed);
    // 啟動清理延後到首幀建構之後（microtask），避免在建構期間變更
    // provider 狀態；`runAtStartup` 自行吸收失敗（僅上報），此處不 await。
    unawaited(Future<void>.microtask(_runStartupMaintenance));
  }

  /// App 啟動時自動執行一次資料清理（每個 ProviderContainer 僅一次）。
  Future<void> _runStartupMaintenance() async {
    // microtask 執行時根元件可能已卸載（極短生命週期），不得再讀取 ref。
    if (!mounted) {
      return;
    }
    await ref.read(lastMaintenanceProvider.notifier).runAtStartup();
  }

  /// 回前景：「今天」可能已改變（跨午夜），重新計算日期相關 provider。
  /// 搜尋結果的「今天」同源，一併失效重算（到期狀態篩選與徽章隨新日期
  /// 判定）。
  void _onResumed() {
    ref.invalidate(todayProvider);
    ref.invalidate(lowStockItemsProvider);
    ref.invalidate(searchResultsProvider);
  }

  @override
  void dispose() {
    _lifecycleListener?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: '居家物品與效期管理',
      routerConfig: ref.watch(routerProvider),
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      locale: const Locale('zh', 'TW'),
      supportedLocales: const <Locale>[Locale('zh', 'TW')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    );
  }
}
