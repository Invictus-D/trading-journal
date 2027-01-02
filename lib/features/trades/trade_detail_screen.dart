import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/color_utils.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/trade_math.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/labeled_field.dart';
import '../psychology/application/psychology_controller.dart';
import '../psychology/domain/psychology_models.dart';
import 'application/trades_controller.dart';
import 'domain/trade_models.dart';
import 'widgets/screenshot_viewer.dart';
import 'widgets/trade_share_card.dart';

/// Phase 1 rich Trade Detail screen showing SL/TP comparison bar, itemized
/// charges, scaling/partial exit legs, chart screenshots (with frosted blur
/// pill full-screen viewer), and rationale/notes.
class TradeDetailScreen extends ConsumerWidget {
  const TradeDetailScreen({required this.tradeId, super.key});

  final String tradeId;

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TradeRecord trade,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Trade?'),
        content: Text('Remove ${trade.symbol} from your journal?'),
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
    if (confirmed != true || !context.mounted) return;
    final actions = ref.read(tradesActionsProvider);
    final messenger = ScaffoldMessenger.of(context);
    await actions.delete(trade.id);
    if (!context.mounted) return;
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 4),
        persist: false,
        content: Text('${trade.symbol} deleted'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            try {
              await actions.restore(trade.id);
            } catch (e) {
              if (context.mounted) {
                messenger.showSnackBar(
                  SnackBar(content: Text('Could not restore trade: $e')),
                );
              }
            }
          },
        ),
      ),
    );
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/trades');
    }
  }

  Future<void> _openAddExitLegDialog(
    BuildContext context,
    WidgetRef ref,
    TradeRecord trade,
  ) async {
    final priceCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(
      text: trade.remainingQty % 1 == 0
          ? trade.remainingQty.toStringAsFixed(0)
          : trade.remainingQty.toString(),
    );
    final feeCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    final submit = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Partial / Final Exit'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LabeledField(
                label: 'Exit Price',
                child: TextField(
                  controller: priceCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(hintText: '0.00'),
                ),
              ),
              const SizedBox(height: 10),
              LabeledField(
                label:
                    'Quantity (Open: ${AppFormatters.price(trade.remainingQty)})',
                child: TextField(
                  controller: qtyCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(hintText: '0'),
                ),
              ),
              const SizedBox(height: 10),
              LabeledField(
                label: 'Charges (optional)',
                child: TextField(
                  controller: feeCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(hintText: '0.00'),
                ),
              ),
              const SizedBox(height: 10),
              LabeledField(
                label: 'Note (optional)',
                child: TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(hintText: 'e.g. TP1 hit'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Add Exit'),
          ),
        ],
      ),
    );

    if (submit == true) {
      final p = double.tryParse(priceCtrl.text.trim()) ?? 0;
      final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
      final fee = double.tryParse(
        feeCtrl.text.trim().isEmpty ? '0' : feeCtrl.text.trim(),
      );
      if (!p.isFinite ||
          !q.isFinite ||
          p <= 0 ||
          q <= 0 ||
          q > trade.remainingQty + trade.totalEntryQty * 1e-12 ||
          fee == null ||
          !fee.isFinite ||
          fee < 0 ||
          DateTime.now().isBefore(trade.entryAt)) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Check exit price, remaining units, time and fees.',
              ),
            ),
          );
        }
      } else if (context.mounted) {
        try {
          await ref
              .read(tradesActionsProvider)
              .addExitLeg(
                trade: trade,
                price: p,
                quantity: q,
                executedAt: DateTime.now(),
                charges: fee,
                note: noteCtrl.text.trim().isEmpty
                    ? null
                    : noteCtrl.text.trim(),
              );
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Could not add exit leg: $e')),
            );
          }
        }
      }
    }

    Future<void>.delayed(const Duration(milliseconds: 300), () {
      priceCtrl.dispose();
      qtyCtrl.dispose();
      feeCtrl.dispose();
      noteCtrl.dispose();
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final trade = ref.watch(tradeByIdProvider(tradeId));

    if (trade == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Trade')),
        body: Center(
          child: Text('Trade not found.', style: TextStyle(color: c.textMuted)),
        ),
      );
    }

    final isLong = trade.direction == TradeDirection.long;
    final net = trade.netPnl;
    final r = trade.rMultiple;

    return Scaffold(
      appBar: AppBar(
        title: Text(trade.symbol),
        actions: [
          IconButton(
            tooltip: 'Duplicate Trade',
            onPressed: () async {
              try {
                final copy = await ref
                    .read(tradesActionsProvider)
                    .duplicate(trade);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Duplicated ${copy.symbol}')),
                );
                context.push('/trades/${copy.id}/edit', extra: copy);
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Could not duplicate trade: $e')),
                  );
                }
              }
            },
            icon: const Icon(Icons.copy_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Share Trade Card',
            onPressed: () => showTradeShareCardSheet(context, trade),
            icon: const Icon(Icons.share_outlined, size: 20),
          ),
          IconButton(
            tooltip: 'Edit Trade',
            onPressed: () => context.push('/trades/${trade.id}/edit'),
            icon: const Icon(Icons.edit_outlined, size: 20),
          ),
          IconButton(
            tooltip: 'Delete Trade',
            onPressed: () => _confirmDelete(context, ref, trade),
            icon: Icon(Icons.delete_outline_rounded, size: 20, color: c.loss),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
        children: [
          // Hero Summary Card.
          AppCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _PillBadge(
                      label: isLong ? 'Buy · Long' : 'Sell · Short',
                      fg: isLong ? c.profit : c.loss,
                      bg: isLong ? c.profitSoft : c.lossSoft,
                    ),
                    _PillBadge(
                      label: trade.market.label,
                      fg: c.textSecondary,
                      bg: c.surfaceElevated,
                    ),
                    _PillBadge(
                      label: trade.status.label,
                      fg: trade.status == TradeStatus.open
                          ? c.accent
                          : c.textSecondary,
                      bg: trade.status == TradeStatus.open
                          ? c.accentSoft
                          : c.surfaceElevated,
                    ),
                    _PillBadge(
                      label: trade.targetOutcomeLabel,
                      fg: c.pnlColor(net),
                      bg: c.pnlSoftColor(net),
                    ),
                  ],
                ),
                if (trade.tags.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in trade.tags)
                        _PillBadge(
                          label: tag.name,
                          fg: parseHexColor(tag.colorHex),
                          bg: parseHexColor(
                            tag.colorHex,
                          ).withValues(alpha: 0.14),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                Text(
                  trade.status == TradeStatus.open && trade.totalExitQty == 0
                      ? 'OPEN POSITION'
                      : 'REALIZED NET P&L',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 4,
                  children: [
                    Text(
                      AppFormatters.amount(net, showSign: true),
                      style: tabularStyle(
                        TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: c.pnlColor(net),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      AppFormatters.pct(trade.returnPct, showSign: true),
                      style: tabularStyle(
                        TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: c.pnlColor(net),
                        ),
                      ),
                    ),
                    if (r != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        AppFormatters.rMultiple(r),
                        style: tabularStyle(
                          TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.pnlColor(r),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _MiniStat(
                      label: 'Avg Entry',
                      value: AppFormatters.price(trade.avgEntryPrice),
                    ),
                    _MiniStat(
                      label: 'Avg Exit',
                      value: trade.avgExitPrice == null
                          ? '—'
                          : AppFormatters.price(trade.avgExitPrice!),
                    ),
                    _MiniStat(label: 'Size', value: trade.quantitySummary),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'In: ${AppFormatters.dateTime(trade.entryAt)}'
                  '${trade.exitAt != null ? '  •  Out: ${AppFormatters.dateTime(trade.exitAt!)}' : ''}',
                  style: tabularStyle(
                    TextStyle(fontSize: 12, color: c.textMuted),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Stop Loss & Target Comparison Card.
          if (trade.stopLoss != null || trade.takeProfit != null) ...[
            _SlTpComparisonCard(trade: trade),
            const SizedBox(height: 14),
          ],

          // Executions / Scaling Legs Card.
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Executions & Scaling',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (trade.remainingQty > 0) ...[
                      const SizedBox(width: 8),
                      TextButton.icon(
                        onPressed: () =>
                            _openAddExitLegDialog(context, ref, trade),
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Add Exit'),
                      ),
                    ],
                  ],
                ),
                if (trade.executions.isEmpty)
                  Text(
                    'Single execution: ${trade.quantitySummary} entered at '
                    '${AppFormatters.price(trade.entryPrice)}'
                    '${trade.exitPrice != null ? ', exited at ${AppFormatters.price(trade.exitPrice!)}' : ''}.',
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  )
                else ...[
                  const SizedBox(height: 6),
                  for (final leg in trade.executions) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: Row(
                        children: [
                          _PillBadge(
                            label: leg.legType == ExecutionLegType.entry
                                ? 'IN'
                                : 'OUT',
                            fg: leg.legType == ExecutionLegType.entry
                                ? c.profit
                                : c.loss,
                            bg: leg.legType == ExecutionLegType.entry
                                ? c.profitSoft
                                : c.lossSoft,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${AppFormatters.price(leg.quantity)} @ ${AppFormatters.price(leg.price)}',
                                  style: tabularStyle(
                                    const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${AppFormatters.dateTime(leg.executedAt)}'
                                  '${leg.note != null ? ' • ${leg.note}' : ''}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: c.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (leg.charges > 0)
                            Text(
                              '-${AppFormatters.amount(leg.charges)}',
                              style: tabularStyle(
                                TextStyle(fontSize: 12, color: c.textMuted),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (trade.remainingQty > 0) ...[
                    const Divider(height: 16),
                    Text(
                      'Remaining Open Qty: ${AppFormatters.price(trade.remainingQty)}',
                      style: tabularStyle(
                        TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.accent,
                        ),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Charges Breakdown Card.
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'P&L & Charges Breakdown',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                _AmountRow(
                  label: 'Gross P&L',
                  value: AppFormatters.amount(trade.grossPnl, showSign: true),
                  valueColor: c.pnlColor(trade.grossPnl),
                ),
                _AmountRow(
                  label: 'Commission',
                  value: AppFormatters.amount(-trade.brokerage),
                ),
                if (trade.stt != 0)
                  _AmountRow(
                    label: 'STT',
                    value: AppFormatters.amount(-trade.stt),
                  ),
                if (trade.gst != 0)
                  _AmountRow(
                    label: 'GST',
                    value: AppFormatters.amount(-trade.gst),
                  ),
                if (trade.executions.fold<double>(
                      0,
                      (sum, leg) => sum + leg.charges,
                    ) !=
                    0)
                  _AmountRow(
                    label: 'Execution leg fees',
                    value: AppFormatters.amount(
                      -trade.executions.fold<double>(
                        0,
                        (sum, leg) => sum + leg.charges,
                      ),
                    ),
                  ),
                _AmountRow(
                  label: 'Other fees',
                  value: AppFormatters.amount(-trade.otherCharges),
                ),
                _AmountRow(
                  label: 'Slippage',
                  value: AppFormatters.amount(-trade.slippage),
                ),
                const Divider(height: 18),
                _AmountRow(
                  label: 'Net P&L',
                  value: AppFormatters.amount(trade.netPnl, showSign: true),
                  valueColor: c.pnlColor(trade.netPnl),
                  bold: true,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Chart Screenshots Gallery.
          if (trade.attachments.isNotEmpty) ...[
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Chart Screenshots (${trade.attachments.length})',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 120,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: trade.attachments.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (context, idx) {
                        final att = trade.attachments[idx];
                        final file = File(att.filePath);
                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => ScreenshotViewerPage.open(
                            context,
                            trade: trade,
                            initialIndex: idx,
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              width: 168,
                              color: c.surfaceElevated,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.file(
                                    file,
                                    cacheWidth: 480,
                                    errorBuilder: (_, error, _) => error is FileSystemException
                                        ? const Icon(Icons.image_outlined, size: 32)
                                        : const Icon(Icons.broken_image_outlined),
                                    fit: BoxFit.cover,
                                  ),
                                  Positioned(
                                    bottom: 6,
                                    left: 6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: Text(
                                        att.kind.label,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          // Psychology, Playbook & Discipline (Phase 5).
          if (trade.playbookId != null ||
              trade.preMood != null ||
              trade.postMood != null ||
              trade.disciplineScore != null ||
              trade.mistakes.isNotEmpty ||
              trade.checklistItems.isNotEmpty) ...[
            _PsychologySummaryCard(trade: trade),
            const SizedBox(height: 14),
          ],

          // Rationale & Notes.
          if (trade.rationale != null || trade.notes != null)
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (trade.setup != null) ...[
                    Text(
                      'SETUP: ${trade.setup!.toUpperCase()}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: c.accent,
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  if (trade.rationale != null) ...[
                    Text(
                      'Trade Rationale',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      trade.rationale!,
                      style: TextStyle(color: c.textSecondary, height: 1.45),
                    ),
                  ],
                  if (trade.rationale != null && trade.notes != null)
                    const SizedBox(height: 12),
                  if (trade.notes != null) ...[
                    Text(
                      'Execution Notes',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      trade.notes!,
                      style: TextStyle(color: c.textSecondary, height: 1.45),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SlTpComparisonCard extends StatelessWidget {
  const _SlTpComparisonCard({required this.trade});

  final TradeRecord trade;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final sl = trade.stopLoss;
    final tp = trade.takeProfit;
    final entry = trade.avgEntryPrice;
    final exit = trade.avgExitPrice;

    final values = <double>[entry, ?sl, ?tp, ?exit];
    final minVal = values.reduce((a, b) => a < b ? a : b);
    final maxVal = values.reduce((a, b) => a > b ? a : b);
    final span = (maxVal - minVal) <= 0 ? 1.0 : (maxVal - minVal);
    double pos(double v) => ((v - minVal) / span).clamp(0.0, 1.0);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'SL vs Target vs Actual Exit',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (trade.plannedRr != null) ...[
                const SizedBox(width: 8),
                Text(
                  '1:${trade.plannedRr!.toStringAsFixed(2)} R:R',
                  style: tabularStyle(
                    TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.accent,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth - 12;
              return SizedBox(
                height: 22,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      height: 4,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: c.surfaceElevated,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    if (sl != null)
                      Positioned(
                        left: pos(sl) * w,
                        child: _MarkerDot(color: c.loss, size: 10),
                      ),
                    if (tp != null)
                      Positioned(
                        left: pos(tp) * w,
                        child: _MarkerDot(color: c.profit, size: 10),
                      ),
                    Positioned(
                      left: pos(entry) * w,
                      child: _MarkerDot(color: c.accent, size: 10),
                    ),
                    if (exit != null)
                      Positioned(
                        left: pos(exit) * w,
                        child: _MarkerDot(
                          color: c.pnlColor(trade.netPnl),
                          size: 14,
                          borderColor: c.textPrimary,
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _MiniStat(
                label: 'Stop Loss',
                value: sl == null ? '—' : AppFormatters.price(sl),
                valueColor: sl == null ? null : c.loss,
              ),
              _MiniStat(
                label: 'Entry',
                value: AppFormatters.price(entry),
                valueColor: c.accent,
              ),
              _MiniStat(
                label: 'Actual Exit',
                value: exit == null ? 'Open' : AppFormatters.price(exit),
                valueColor: exit == null ? null : c.pnlColor(trade.netPnl),
              ),
              _MiniStat(
                label: 'Target',
                value: tp == null ? '—' : AppFormatters.price(tp),
                valueColor: tp == null ? null : c.profit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MarkerDot extends StatelessWidget {
  const _MarkerDot({required this.color, required this.size, this.borderColor});

  final Color color;
  final double size;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: borderColor == null
            ? null
            : Border.all(color: borderColor!, width: 2),
      ),
    );
  }
}

class _PillBadge extends StatelessWidget {
  const _PillBadge({required this.label, required this.fg, required this.bg});

  final String label;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.4,
          color: fg,
        ),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value, this.valueColor});

  final String label;
  final String value;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: c.textMuted)),
          const SizedBox(height: 2),
          Text(
            value,
            style: tabularStyle(
              TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: valueColor ?? c.textPrimary,
              ),
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _AmountRow extends StatelessWidget {
  const _AmountRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.bold = false,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: bold ? 14 : 13,
                fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                color: bold ? c.textPrimary : c.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            style: tabularStyle(
              TextStyle(
                fontSize: bold ? 15 : 13,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                color: valueColor ?? c.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PsychologySummaryCard extends ConsumerWidget {
  const _PsychologySummaryCard({required this.trade});

  final TradeRecord trade;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final playbooks =
        ref.watch(playbooksStreamProvider).value ?? const <PlaybookModel>[];
    PlaybookModel? linkedPlaybook;
    if (trade.playbookId != null) {
      for (final pb in playbooks) {
        if (pb.id == trade.playbookId) {
          linkedPlaybook = pb;
          break;
        }
      }
    }

    final checkedCount = trade.checklistItems.where((i) => i.isChecked).length;
    final totalChecklist = trade.checklistItems.length;
    final score = trade.disciplineScore;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Psychology & Discipline',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (score != null) ...[
                const SizedBox(width: 8),
                _PillBadge(
                  label: 'SCORE $score/100',
                  fg: score >= 80
                      ? c.profit
                      : score >= 60
                      ? c.warning
                      : c.loss,
                  bg:
                      (score >= 80
                              ? c.profit
                              : score >= 60
                              ? c.warning
                              : c.loss)
                          .withValues(alpha: 0.14),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (linkedPlaybook != null)
                _PillBadge(
                  label: 'Playbook: ${linkedPlaybook.name}',
                  fg: parseHexColor(linkedPlaybook.colorHex),
                  bg: parseHexColor(
                    linkedPlaybook.colorHex,
                  ).withValues(alpha: 0.14),
                ),
              if (trade.preMood != null && trade.preMood!.isNotEmpty)
                _PillBadge(
                  label: 'Pre: ${trade.preMood!}',
                  fg: c.accent,
                  bg: c.accentSoft,
                ),
              if (trade.postMood != null && trade.postMood!.isNotEmpty)
                _PillBadge(
                  label: 'Post: ${trade.postMood!}',
                  fg: c.textSecondary,
                  bg: c.surfaceElevated,
                ),
              if (totalChecklist > 0)
                _PillBadge(
                  label: 'Checklist $checkedCount/$totalChecklist',
                  fg: checkedCount == totalChecklist ? c.profit : c.warning,
                  bg: (checkedCount == totalChecklist ? c.profit : c.warning)
                      .withValues(alpha: 0.14),
                ),
            ],
          ),
          if (trade.mistakes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'MISTAKES FLAGGED',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.6,
                color: c.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final m in trade.mistakes)
                  _PillBadge(
                    label: m.estimatedCost != null
                        ? '${m.name} (${AppFormatters.amount(m.estimatedCost!)})'
                        : m.name,
                    fg: parseHexColor(m.colorHex),
                    bg: parseHexColor(m.colorHex).withValues(alpha: 0.14),
                  ),
              ],
            ),
          ],
          if (totalChecklist > 0) ...[
            const SizedBox(height: 12),
            for (final item in trade.checklistItems)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Icon(
                      item.isChecked
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 16,
                      color: item.isChecked ? c.profit : c.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.label,
                        style: TextStyle(
                          fontSize: 12,
                          color: item.isChecked ? c.textSecondary : c.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
