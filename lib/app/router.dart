import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/widgets/floating_nav_dock.dart';
import '../features/analytics/analytics_screen.dart';
import '../features/calendar/calendar_screen.dart';
import '../features/calendar/daily_review_screen.dart';
import '../features/calendar/weekly_review_screen.dart';
import '../features/cloud/cloud_sync_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/data_io/data_io_screen.dart';
import '../features/more/more_screen.dart';
import '../features/onboarding/setup_wizard_screen.dart';
import '../features/psychology/playbooks_screen.dart';
import '../features/psychology/psychology_screen.dart';
import '../features/risk/accounts_screen.dart';
import '../features/risk/domain/risk_models.dart';
import '../features/risk/position_calculator_screen.dart';
import '../features/settings/about_screen.dart';
import '../features/settings/appearance_screen.dart';
import '../features/settings/update_checker.dart';
import '../features/splash/splash_screen.dart';
import '../features/tags/tags_screen.dart';
import '../features/trades/application/trades_controller.dart';
import '../features/trades/domain/trade_models.dart';
import '../features/trades/trade_detail_screen.dart';
import '../features/trades/trade_form_screen.dart';
import '../features/trades/trades_screen.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/splash',
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/setup',
        builder: (context, state) => const SetupWizardScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return _AppShell(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const DashboardScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/trades',
                builder: (context, state) => const TradesScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/calendar',
                builder: (context, state) => const CalendarScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/analytics',
                builder: (context, state) => const AnalyticsScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(path: '/more', builder: (context, state) => const MoreScreen()),
      GoRoute(
        path: '/appearance',
        builder: (context, state) => const AppearanceScreen(),
      ),
      GoRoute(
        path: '/about',
        builder: (context, state) => const AboutScreen(),
      ),
      GoRoute(
        path: '/calendar/day/:dateKey',
        builder: (context, state) =>
            DailyReviewScreen(dateKey: state.pathParameters['dateKey']!),
      ),
      GoRoute(
        path: '/calendar/week/:weekStartKey',
        builder: (context, state) => WeeklyReviewScreen(
          weekStartKey: state.pathParameters['weekStartKey']!,
        ),
      ),
      GoRoute(path: '/tags', builder: (context, state) => const TagsScreen()),
      GoRoute(
        path: '/psychology',
        builder: (context, state) => const PsychologyScreen(),
      ),
      GoRoute(
        path: '/playbooks',
        builder: (context, state) => const PlaybooksScreen(),
      ),
      GoRoute(
        path: '/accounts',
        builder: (context, state) => const AccountsScreen(),
      ),
      GoRoute(
        path: '/calculator',
        builder: (context, state) => const PositionCalculatorScreen(),
      ),
      GoRoute(
        path: '/data-io',
        builder: (context, state) => const DataIoScreen(),
      ),
      GoRoute(
        path: '/cloud',
        builder: (context, state) => const CloudSyncScreen(),
      ),
      GoRoute(
        path: '/trades/new',
        builder: (context, state) => TradeFormScreen(
          prefill: state.extra is TradePrefillArgs
              ? state.extra as TradePrefillArgs
              : null,
        ),
      ),
      GoRoute(
        path: '/trades/:id',
        builder: (context, state) =>
            TradeDetailScreen(tradeId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/trades/:id/edit',
        builder: (context, state) => _EditTradeLoader(
          tradeId: state.pathParameters['id']!,
          initialTrade: state.extra is TradeRecord
              ? state.extra as TradeRecord
              : null,
        ),
      ),
    ],
  );
});

class _EditTradeLoader extends ConsumerWidget {
  const _EditTradeLoader({required this.tradeId, this.initialTrade});

  final String tradeId;
  final TradeRecord? initialTrade;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (initialTrade != null) {
      return TradeFormScreen(existingTrade: initialTrade);
    }
    final loadState = ref.watch(
      allTradesStreamProvider.select(
        (s) => (isLoading: s.isLoading, hasError: s.hasError),
      ),
    );
    if (loadState.isLoading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edit Trade')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (loadState.hasError) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edit Trade')),
        body: const Center(child: Text('Could not load trade.')),
      );
    }
    final trade = ref.watch(tradeByIdProvider(tradeId));
    if (trade == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Edit Trade')),
        body: const Center(child: Text('Trade not found.')),
      );
    }
    return TradeFormScreen(existingTrade: trade);
  }
}

class _AppShell extends StatefulWidget {
  const _AppShell({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<_AppShell> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUpdates();
    });
  }

  Future<void> _checkUpdates() async {
    final update = await UpdateCheckerService.checkIfDue();
    if (!mounted || update == null) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    await showAppUpdateDialog(context, update);
  }

  @override
  Widget build(BuildContext context) {
    final navigationShell = widget.navigationShell;
    return PopScope(
      canPop: navigationShell.currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (navigationShell.currentIndex != 0) {
          navigationShell.goBranch(0);
        }
      },
      child: Scaffold(
        // Each tab already paints its own opaque Scaffold.
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: navigationShell,
        bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : FloatingNavDock(
                blur: false,
                currentIndex: const [0, 1, 1, 2][navigationShell.currentIndex],
                onSelectTab: (tab) {
                  final index = tab == 2 ? 3 : tab;
                  navigationShell.goBranch(
                    index,
                    initialLocation: index == navigationShell.currentIndex,
                  );
                },
              ),
      ),
    );
  }
}
