import '../../core/widgets/floating_nav_dock.dart';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/color_utils.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/trade_math.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/blur_pill.dart';
import '../analytics/application/analytics_controller.dart';
import '../analytics/widgets/dashboard_filter_bar.dart';
import 'application/trades_controller.dart';
import '../risk/application/risk_controller.dart';
import '../risk/domain/risk_models.dart';
import 'domain/trade_filters.dart';
import 'domain/trade_models.dart';
import 'widgets/trade_filter_sheet.dart';

/// Phase 1 & Phase 2 live Trades log with text search (symbol, notes, rationale,
/// setup, tags), frosted Blur Pill filter/sort bar, quick filter chips, color-
/// coded tag pills, quick actions, and swipe-to-delete Undo.
class TradesScreen extends ConsumerStatefulWidget {
  const TradesScreen({super.key});

  @override
  ConsumerState<TradesScreen> createState() => _TradesScreenState();
}

class _TradesScreenState extends ConsumerState<TradesScreen> {
  late final TextEditingController _searchCtrl;
  final Set<String> _pendingDeleteIds = {};
  final Set<String> _selectedIds = {};
  bool _selectionMode = false;
  Timer? _searchTimer;

  void _toggleSelect(String tradeId) {
    setState(() {
      if (!_selectionMode) _selectionMode = true;
      if (!_selectedIds.add(tradeId)) {
        _selectedIds.remove(tradeId);
      }
      if (_selectedIds.isEmpty) _selectionMode = false;
    });
  }

  void _exitSelection() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  Future<void> _bulkDelete(List<TradeRecord> trades) async {
    final targets = trades.where((t) => _selectedIds.contains(t.id)).toList();
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Delete ${targets.length} trade${targets.length == 1 ? '' : 's'}?',
        ),
        content: const Text(
          'Deleted trades can be restored immediately using Undo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.loss,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final actions = ref.read(tradesActionsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final targetIds = [for (final t in targets) t.id];
    await Future.wait(targetIds.map(actions.delete));
    if (!mounted) return;
    final count = targets.length;
    _exitSelection();
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 4),
        persist: false,
        content: Text('Deleted $count trade${count == 1 ? '' : 's'}'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            try {
              for (final id in targetIds) {
                await actions.restore(id);
              }
            } catch (e) {
              if (mounted) {
                messenger.showSnackBar(
                  SnackBar(content: Text('Could not restore trades: $e')),
                );
              }
            }
          },
        ),
      ),
    );
  }

  Future<void> _bulkMoveAccount(List<TradeRecord> trades) async {
    final targets = trades.where((t) => _selectedIds.contains(t.id)).toList();
    if (targets.isEmpty) return;
    final accounts =
        ref.read(accountsStreamProvider).value ?? const <AccountModel>[];
    if (accounts.isEmpty) return;
    final pickedId = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Text(
                'Move ${targets.length} trade${targets.length == 1 ? '' : 's'} to account',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            for (final acc in accounts)
              ListTile(
                title: Text(acc.name),
                subtitle: Text('${acc.marketType.toUpperCase()} • ${acc.currency}'),
                onTap: () => Navigator.of(ctx).pop(acc.id),
              ),
          ],
        ),
      ),
    );
    if (pickedId == null || !mounted) return;
    final repo = ref.read(tradeRepositoryProvider);
    final updated = [
      for (final t in targets)
        t.copyWith(accountId: pickedId, updatedAt: DateTime.now()),
    ];
    try {
      await repo.saveAll(updated);
      if (!mounted) return;
      _exitSelection();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Moved ${updated.length} trade${updated.length == 1 ? '' : 's'}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not move trades: $e')),
      );
    }
  }
  void _search(String value) {
    _searchTimer?.cancel();
    if (value.isEmpty) {
      ref.read(tradeFilterProvider.notifier).setQuery('');
      return;
    }
    _searchTimer = Timer(const Duration(milliseconds: 220), () {
      if (mounted) ref.read(tradeFilterProvider.notifier).setQuery(value);
    });
  }

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController(
      text: ref.read(tradeFilterProvider).query,
    );
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _deleteWithUndo(TradeRecord trade) async {
    setState(() => _pendingDeleteIds.add(trade.id));
    final actions = ref.read(tradesActionsProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await actions.delete(trade.id);
    } catch (_) {
      if (mounted) {
        setState(() => _pendingDeleteIds.remove(trade.id));
      }
      return;
    }
    if (!mounted) return;
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 4),
        persist: false,
        content: Text('${trade.symbol} deleted'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            if (mounted) {
              setState(() => _pendingDeleteIds.remove(trade.id));
            }
            try {
              await actions.restore(trade.id);
            } catch (e) {
              if (mounted) {
                messenger.showSnackBar(
                  SnackBar(content: Text('Could not restore trade: $e')),
                );
              }
            }
          },
        ),
      ),
    );
  }

  void _resetFilters() {
    _searchTimer?.cancel();
    _searchCtrl.clear();
    ref.read(tradeFilterProvider.notifier).reset();
    ref.read(activeAccountIdProvider.notifier).select(null);
    ref.read(dashboardFilterProvider.notifier).setAccount(null);
  }

  List<TradeRecord>? _statsTrades;
  Map<String, String> _statsUnits = const {};
  bool? _statsOpenOnly;
  ({int openCount, int closedCount, Set<String> currencies, double netTotal})? _cachedStats;

  ({int openCount, int closedCount, Set<String> currencies, double netTotal}) _statsFor(
    List<TradeRecord> trades, Map<String, String> units, bool openOnly,
  ) {
    if (identical(_statsTrades, trades) && _statsOpenOnly == openOnly &&
        _statsUnits.length == units.length &&
        units.entries.every((e) => _statsUnits[e.key] == e.value)) {
      return _cachedStats!;
    }
    var openCount = 0;
    var netTotal = 0.0;
    final currencies = <String>{};
    for (final trade in trades) {
      if (trade.status == TradeStatus.open) openCount++;
      final cur = units[trade.accountId];
      if (cur != null) currencies.add(cur);
      if (openOnly || trade.status == TradeStatus.closed || trade.totalExitQty > 0) {
        netTotal += trade.netPnl;
      }
    }
    _statsTrades = trades;
    _statsUnits = units;
    _statsOpenOnly = openOnly;
    return _cachedStats = (
      openCount: openCount,
      closedCount: trades.length - openCount,
      currencies: currencies,
      netTotal: netTotal,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final units = {
      for (final a
          in ref.watch(allAccountsIncludingArchivedProvider).value ??
              const <AccountModel>[])
        a.id: a.currency,
    };
    final tradesState = ref.watch(
      allTradesStreamProvider.select(
        (s) => (
          isLoading: s.isLoading,
          hasValue: s.hasValue,
          hasError: s.hasError,
          error: s.error,
          hasAnyTrades: s.value?.isNotEmpty ?? false,
        ),
      ),
    );
    final hasAnyTrades = tradesState.hasAnyTrades;
    final filter = ref.watch(tradeFilterProvider);
    final notifier = ref.read(tradeFilterProvider.notifier);
    final rawFiltered = ref.watch(filteredTradesProvider);
    final filteredTrades = _pendingDeleteIds.isEmpty
        ? rawFiltered
        : rawFiltered
              .where((t) => !_pendingDeleteIds.contains(t.id))
              .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Journal'),
        bottom: const JournalSwitch(calendar: false),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 156),
                child: const GlobalAccountPill(),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Manage Tags',
            onPressed: () => context.push('/tags'),
            icon: Icon(Icons.label_outline_rounded, color: c.textSecondary),
          ),
          if (hasAnyTrades)
            IconButton(
              tooltip: 'Log Trade',
              onPressed: () => context.push('/trades/new'),
              icon: Icon(Icons.add_circle_outline_rounded, color: c.accent),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: tradesState.isLoading && !tradesState.hasValue
          ? const Center(child: CircularProgressIndicator())
          : tradesState.hasError && !tradesState.hasValue
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Could not load trades: ${tradesState.error}',
                  style: TextStyle(color: c.loss),
                ),
              ),
            )
          : Builder(
              builder: (_) {
                if (!hasAnyTrades) {
            return LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 16, 16, dockInset(context)),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - dockInset(context) - 32)
                        .clamp(0.0, double.infinity),
                  ),
                  child: Center(
                    child: AppCard(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.candlestick_chart_rounded,
                            size: 46,
                            color: c.textMuted,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No trades logged yet',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Log a Forex, CFD or crypto trade. Add notes and charts whenever you like.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: c.textMuted, fontSize: 13),
                          ),
                          const SizedBox(height: 18),
                          FilledButton.icon(
                            onPressed: () => context.push('/trades/new'),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Log First Trade'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          final stats = _statsFor(filteredTrades, units, filter.status == TradeStatus.open);
          final openCount = stats.openCount;
          final closedCount = stats.closedCount;
          final currencies = units.isEmpty ? const <String>{} : stats.currencies;
          final isOpenOnly = filter.status == TradeStatus.open;
          final netTotal = stats.netTotal;

          final now = ref.watch(journalDayProvider);
          final yesterday = DateTime(now.year, now.month, now.day - 1);
          final localizations = MaterialLocalizations.of(context);

          return CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Search field across symbol, notes, rationale, setup, and tags.
                      TextField(
                        controller: _searchCtrl,
                        onChanged: _search,
                        onSubmitted: (v) {
                          _searchTimer?.cancel();
                          notifier.setQuery(v);
                        },
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Search symbol, notes, setup, tag…',
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 20,
                            color: c.textMuted,
                          ),
                          suffixIcon: filter.query.isNotEmpty
                              ? IconButton(
                                  tooltip: 'Clear search',
                                  onPressed: () {
                                    _searchTimer?.cancel();
                                    _searchCtrl.clear();
                                    notifier.setQuery('');
                                  },
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                )
                              : null,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Horizontal frosted Blur Pill filter & quick-chip strip.
                      SizedBox(
                        height: 40,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            Center(
                              child: BlurPill(
                                sigma: 0,
                                elevated: true,
                                showBorder: true,
                                backgroundColor: filter.hasActiveFilters
                                    ? c.accentSoft
                                    : (Theme.of(context).brightness ==
                                              Brightness.dark
                                          ? (c.background == Colors.black
                                                ? c.surface
                                                : const Color(0xFF171A21))
                                          : c.surface),
                                borderColor: filter.hasActiveFilters
                                    ? c.accent.withValues(alpha: 0.45)
                                    : (Theme.of(context).brightness ==
                                              Brightness.dark
                                          ? c.border.withValues(alpha: 0.9)
                                          : c.border),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 7,
                                ),
                                onTap: () => TradeFilterSheet.open(context),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.tune_rounded,
                                      size: 15,
                                      color: filter.hasActiveFilters
                                          ? c.accent
                                          : c.textPrimary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      filter.activeFilterCount > 0
                                          ? 'Filters (${filter.activeFilterCount})'
                                          : 'Filters',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: filter.hasActiveFilters
                                            ? c.accent
                                            : c.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Center(
                              child: _QuickFilterChip(
                                label: 'Win',
                                active: filter.outcome == TradeOutcomeFilter.win,
                                activeColor: c.profit,
                                onTap: () => notifier.setOutcome(
                                  filter.outcome == TradeOutcomeFilter.win
                                      ? TradeOutcomeFilter.all
                                      : TradeOutcomeFilter.win,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Center(
                              child: _QuickFilterChip(
                                label: 'Loss',
                                active:
                                    filter.outcome == TradeOutcomeFilter.loss,
                                activeColor: c.loss,
                                onTap: () => notifier.setOutcome(
                                  filter.outcome == TradeOutcomeFilter.loss
                                      ? TradeOutcomeFilter.all
                                      : TradeOutcomeFilter.loss,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Center(
                              child: _QuickFilterChip(
                                label: 'Open',
                                active: filter.status == TradeStatus.open,
                                activeColor: c.accent,
                                onTap: () => notifier.setStatus(
                                  filter.status == TradeStatus.open
                                      ? null
                                      : TradeStatus.open,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            for (final market in TradeMarket.supported) ...[
                              Center(
                                child: _QuickFilterChip(
                                  label: market.label,
                                  active: filter.markets.contains(market),
                                  activeColor: c.accent,
                                  onTap: () => notifier.toggleMarket(market),
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            if (filter.hasActiveFilters ||
                                filter.hasNonDefaultSort) ...[
                              const SizedBox(width: 4),
                              Center(
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: _resetFilters,
                                  child: const Text('Reset'),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Summary strip reflecting currently filtered trades.
                      Row(
                        children: [
                          Expanded(
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                _SummaryChip(
                                  label: 'Shown',
                                  value: '${filteredTrades.length}',
                                  color: c.textPrimary,
                                ),
                                _SummaryChip(
                                  label: 'Open',
                                  value: '$openCount',
                                  color: openCount > 0 ? c.accent : c.textMuted,
                                ),
                                _SummaryChip(
                                  label: 'Closed',
                                  value: '$closedCount',
                                  color: c.textSecondary,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                currencies.length > 1
                                    ? 'Mixed FX'
                                    : AppFormatters.money(
                                        netTotal,
                                        currency: currencies.length == 1
                                            ? currencies.first
                                            : null,
                                        showSign: true,
                                      ),
                                style: tabularStyle(
                                  TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: currencies.length > 1
                                        ? c.textSecondary
                                        : c.pnlColor(netTotal),
                                  ),
                                ),
                              ),
                              if (currencies.length <= 1)
                                Text(
                                  isOpenOnly ? 'Open fees' : 'Realized',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: c.textMuted,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_selectionMode)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                    child: AppCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${_selectedIds.length} selected',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                if (_selectedIds.length ==
                                    filteredTrades.length) {
                                  _selectedIds.clear();
                                } else {
                                  _selectedIds
                                    ..clear()
                                    ..addAll(filteredTrades.map((t) => t.id));
                                }
                              });
                            },
                            child: Text(
                              _selectedIds.length == filteredTrades.length
                                  ? 'None'
                                  : 'All',
                            ),
                          ),
                          IconButton(
                            tooltip: 'Move account',
                            onPressed: () => _bulkMoveAccount(filteredTrades),
                            icon: const Icon(
                              Icons.drive_file_move_outlined,
                              size: 20,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Delete selected',
                            onPressed: () => _bulkDelete(filteredTrades),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                              color: c.loss,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Cancel',
                            onPressed: _exitSelection,
                            icon: const Icon(Icons.close_rounded, size: 20),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (filteredTrades.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.filter_alt_off_outlined,
                            size: 40,
                            color: c.textMuted,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'No matching trades',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Try clearing your search or active filters.',
                            style: TextStyle(color: c.textMuted),
                          ),
                          const SizedBox(height: 14),
                          OutlinedButton(
                            onPressed: _resetFilters,
                            child: const Text('Reset Filters'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    dockInset(context),
                  ),
                  sliver: SliverList.separated(
                    itemCount: filteredTrades.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final trade = filteredTrades[index];
                      final day = trade.entryAt.toLocal();
                      final firstInDay =
                          filter.sortBy == TradeSortBy.dateDesc &&
                          (index == 0 ||
                              !DateUtils.isSameDay(
                                day,
                                filteredTrades[index - 1].entryAt.toLocal(),
                              ));
                      final label = DateUtils.isSameDay(day, now)
                          ? 'Today'
                          : DateUtils.isSameDay(day, yesterday)
                          ? 'Yesterday'
                          : localizations.formatMediumDate(day);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (firstInDay)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Text(
                                label,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                          GestureDetector(
                            onLongPress: () => _toggleSelect(trade.id),
                            child: Dismissible(
                              key: ValueKey(trade.id),
                              direction: _selectionMode
                                  ? DismissDirection.none
                                  : DismissDirection.endToStart,
                              background: Container(
                                alignment: Alignment.centerRight,
                                padding: const EdgeInsets.only(right: 20),
                                decoration: BoxDecoration(
                                  color: c.lossSoft,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Icon(
                                  Icons.delete_outline_rounded,
                                  color: c.loss,
                                ),
                              ),
                              onDismissed: (_) => _deleteWithUndo(trade),
                              child: Stack(
                                children: [
                                  DecoratedBox(
                                    decoration: _selectedIds.contains(trade.id)
                                        ? BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                            border: Border.all(
                                              color: c.accent,
                                              width: 1.8,
                                            ),
                                          )
                                        : const BoxDecoration(),
                                    child: _TradeLogCard(
                                      trade: trade,
                                      onTap: _selectionMode
                                          ? () => _toggleSelect(trade.id)
                                          : () => context.push(
                                              '/trades/${trade.id}',
                                            ),
                                      onEdit: () => context.push(
                                        '/trades/${trade.id}/edit',
                                      ),
                                      onDuplicate: () async {
                                        try {
                                          final copy = await ref
                                              .read(tradesActionsProvider)
                                              .duplicate(trade);
                                          if (!mounted) return;
                                          ScaffoldMessenger.of(
                                            this.context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Duplicated ${copy.symbol}',
                                              ),
                                            ),
                                          );
                                        } catch (e) {
                                          if (!mounted) return;
                                          ScaffoldMessenger.of(
                                            this.context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                'Could not duplicate trade: $e',
                                              ),
                                            ),
                                          );
                                        }
                                      },
                                      onDelete: () => _deleteWithUndo(trade),
                                    ),
                                  ),
                                  if (_selectedIds.contains(trade.id))
                                    Positioned(
                                      top: 8,
                                      right: 8,
                                      child: Icon(
                                        Icons.check_circle_rounded,
                                        size: 18,
                                        color: c.accent,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _QuickFilterChip extends StatelessWidget {
  const _QuickFilterChip({
    required this.label,
    required this.active,
    required this.activeColor,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return BlurPill(
      sigma: 0,
      elevated: true,
      showBorder: true,
      backgroundColor: active
          ? activeColor.withValues(alpha: 0.18)
          : (isDark
                ? (c.background == Colors.black
                      ? c.surface
                      : const Color(0xFF171A21))
                : c.surface),
      borderColor: active
          ? activeColor.withValues(alpha: 0.45)
          : (isDark ? c.border.withValues(alpha: 0.9) : c.border),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      onTap: onTap,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: active ? FontWeight.w700 : FontWeight.w600,
          color: active ? activeColor : c.textSecondary,
        ),
      ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  const _SummaryChip({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.surfaceElevated,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$label ', style: TextStyle(fontSize: 11, color: c.textMuted)),
          Text(
            value,
            style: tabularStyle(
              TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TradeLogCard extends StatelessWidget {
  const _TradeLogCard({
    required this.trade,
    required this.onTap,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
  });

  final TradeRecord trade;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isLong = trade.direction == TradeDirection.long;
    final net = trade.netPnl;
    final r = trade.rMultiple;

    return AppCard(
      onTap: onTap,
      borderRadius: 16,
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: isLong ? c.profitSoft : c.lossSoft,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                isLong ? 'LONG' : 'SHORT',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: isLong ? c.profit : c.loss,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        trade.symbol,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (trade.status == TradeStatus.open) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: c.accentSoft,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'OPEN',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            color: c.accent,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        '${AppFormatters.shortDate(trade.entryAt)}'
                        ' • ${trade.market.label}'
                        ' • ${trade.quantitySummary}',
                        style: TextStyle(fontSize: 11, color: c.textMuted),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (trade.attachments.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.image_outlined, size: 13, color: c.textMuted),
                    ],
                    if (trade.executions.length > 1) ...[
                      const SizedBox(width: 4),
                      Icon(Icons.layers_outlined, size: 13, color: c.textMuted),
                    ],
                  ],
                ),
                if (trade.tags.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final tag in trade.tags.take(2))
                        _CompactTagPill(tag: tag),
                      if (trade.tags.length > 2)
                        Text(
                          '+${trade.tags.length - 2}',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: c.textMuted,
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                AppFormatters.amount(net, showSign: true),
                style: tabularStyle(
                  TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: c.pnlColor(net),
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                trade.status == TradeStatus.open && trade.totalExitQty == 0
                    ? (trade.totalCharges > 0 ? 'Open fee' : 'Open')
                    : (r != null
                          ? AppFormatters.rMultiple(r)
                          : AppFormatters.pct(trade.returnPct, showSign: true)),
                style: tabularStyle(
                  TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color:
                        trade.status == TradeStatus.open &&
                            trade.totalExitQty == 0
                        ? c.textMuted
                        : (r != null ? c.pnlColor(r) : c.textMuted),
                  ),
                ),
              ),
            ],
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert_rounded, size: 18, color: c.textMuted),
            onSelected: (action) {
              switch (action) {
                case 'edit':
                  onEdit();
                case 'duplicate':
                  onDuplicate();
                case 'delete':
                  onDelete();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'edit', child: Text('Edit')),
              PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
    );
  }
}

class _CompactTagPill extends StatelessWidget {
  const _CompactTagPill({required this.tag});

  final TagModel tag;

  @override
  Widget build(BuildContext context) {
    final color = parseHexColor(tag.colorHex);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        tag.name,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
