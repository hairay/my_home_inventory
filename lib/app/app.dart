import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/router.dart';

/// App 根元件：MaterialApp.router + zh-TW 本地化 + Material 3（teal seed）。
///
/// 本地化使用 material_ui 的 `GlobalMaterialLocalizations.delegates`，
/// 同時涵蓋 Material／Widgets／Cupertino 三組委派（Flutter 3.47 起此三類
/// 由 material_ui／cupertino_ui 提供，flutter_localizations 內同名類別已
/// 標記 deprecated）。
class MyHomeInventoryApp extends ConsumerWidget {
  const MyHomeInventoryApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
