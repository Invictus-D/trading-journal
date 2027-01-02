import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trading_journal/core/theme/app_theme.dart';
import 'package:trading_journal/features/risk/application/risk_controller.dart';
import 'package:trading_journal/features/risk/domain/risk_models.dart';
import 'package:trading_journal/features/trades/application/tags_controller.dart';
import 'package:trading_journal/features/trades/application/trades_controller.dart';
import 'package:trading_journal/features/trades/trade_form_screen.dart';

void main() {
  testWidgets('Compact Android entry switches markets and live P&L', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final date = DateTime(2026);
    final accounts = [
      for (final key in ['cfd', 'forex', 'crypto'])
        AccountModel(
          id: key,
          name: key.toUpperCase(),
          marketType: key,
          currency: 'USD',
          createdAt: date,
          updatedAt: date,
        ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          bootstrapProvider.overrideWith((ref) async => const []),
          accountsStreamProvider.overrideWith((ref) => Stream.value(accounts)),
          tagsStreamProvider.overrideWith((ref) => Stream.value(const [])),
          dailyRiskStatusesProvider.overrideWith((ref) => const []),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const TradeFormScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('F&O'), findsNothing);
    await tester.tap(find.widgetWithText(InkWell, 'XAUUSD'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(1), '2640.5');
    await tester.enterText(fields.at(2), '2645.5');
    await tester.enterText(fields.at(3), '5');
    await tester.pumpAndSettle();
    expect(find.text('+25.00'), findsOneWidget);
    await tester.tap(find.text('Sell / Short'));
    await tester.pumpAndSettle();
    expect(find.text('-25.00'), findsOneWidget);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Exit price'), findsNothing);
    await tester.tap(find.text('Crypto'));
    await tester.pumpAndSettle();
    expect(find.text('Lots'), findsNothing);
    expect(find.widgetWithText(InkWell, 'BTCUSDT'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
