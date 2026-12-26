import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:my_home_inventory/app/shell/app_shell.dart';
import 'package:my_home_inventory/features/search/presentation/search_page.dart';

import '../helpers/pump_app.dart';
import '../helpers/test_database.dart';

void main() {
  testWidgets(
    'TC-PLAT-01: wide screen (>1024px) renders 3-pane rail and Ctrl+K opens search',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = createTestDatabase();
      addTearDown(() => disposeTreeBeforeClose(tester));
      await pumpApp(tester, db: db);

      expect(find.byKey(const Key('shell_desktop_rail')), findsOneWidget);
      expect(find.byKey(const Key('shell_desktop_sidebar')), findsOneWidget);
      expect(find.byType(BottomAppBar), findsNothing);
      expect(find.text('NFC'), findsNothing);

      // Press Ctrl+K → switches to Search tab.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      final shell = tester.widget<AppShell>(find.byType(AppShell));
      expect(shell.navigationShell.currentIndex, 2);
      expect(find.byType(SearchPage), findsOneWidget);
    },
  );
}
