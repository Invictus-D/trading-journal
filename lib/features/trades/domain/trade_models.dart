import '../../../core/utils/trade_math.dart';
import '../../../core/utils/formatters.dart';
import '../../psychology/domain/psychology_models.dart';

/// Market segment values matching DB `market` column.
enum TradeMarket {
  equity('equity', 'Equity'),
  fno('fno', 'F&O'),
  cfd('cfd', 'CFD'),
  forex('forex', 'Forex'),
  crypto('crypto', 'Crypto');

  const TradeMarket(this.key, this.label);
  final String key;
  final String label;

  // Keep legacy keys readable without offering them on new trades.
  static const supported = [forex, cfd, crypto];

  static TradeMarket forAccount(String? key) =>
      supported.firstWhere((m) => m.key == key, orElse: () => cfd);

  List<String> get shortcuts => switch (this) {
    TradeMarket.forex => const ['EURUSD', 'GBPUSD', 'USDJPY'],
    TradeMarket.cfd => const ['XAUUSD', 'US30', 'NAS100'],
    TradeMarket.crypto => const ['BTCUSDT', 'ETHUSDT', 'SOLUSDT'],
    _ => const [],
  };

  /// Curated offline catalog used for instant autocomplete suggestions.
  List<String> get popularSymbols => switch (this) {
    TradeMarket.forex => const [
      'EURUSD',
      'GBPUSD',
      'USDJPY',
      'GBPJPY',
      'AUDUSD',
      'USDCAD',
      'EURJPY',
      'USDCHF',
      'NZDUSD',
      'EURGBP',
    ],
    TradeMarket.cfd => const [
      'XAUUSD',
      'US30',
      'NAS100',
      'XAGUSD',
      'US500',
      'USOIL',
      'UKOIL',
      'GER40',
      'UK100',
      'JP225',
    ],
    TradeMarket.crypto => const [
      'BTCUSDT',
      'ETHUSDT',
      'SOLUSDT',
      'XRPUSDT',
      'BNBUSDT',
      'DOGEUSDT',
      'PEPEUSDT',
      'ADAUSDT',
      'AVAXUSDT',
      'LINKUSDT',
    ],
    _ => const [],
  };

  static TradeMarket fromKey(String key) {
    return TradeMarket.values.firstWhere(
      (m) => m.key == key,
      orElse: () => TradeMarket.equity,
    );
  }
}

/// Trade lifecycle status matching DB `status` column.
enum TradeStatus {
  open('open', 'OPEN'),
  closed('closed', 'CLOSED');

  const TradeStatus(this.key, this.label);
  final String key;
  final String label;

  static TradeStatus fromKey(String key) {
    return TradeStatus.values.firstWhere(
      (s) => s.key == key,
      orElse: () => TradeStatus.closed,
    );
  }
}

/// Execution leg type matching DB `leg_type` column.
enum ExecutionLegType {
  entry('entry', 'Entry'),
  exit('exit', 'Exit');

  const ExecutionLegType(this.key, this.label);
  final String key;
  final String label;

  static ExecutionLegType fromKey(String key) {
    return ExecutionLegType.values.firstWhere(
      (t) => t.key == key,
      orElse: () => ExecutionLegType.entry,
    );
  }
}

/// Chart attachment category matching DB `kind` column.
enum AttachmentKind {
  entryChart('entry_chart', 'Entry Chart'),
  exitChart('exit_chart', 'Exit Chart'),
  other('other', 'Attachment');

  const AttachmentKind(this.key, this.label);
  final String key;
  final String label;

  static AttachmentKind fromKey(String key) {
    return AttachmentKind.values.firstWhere(
      (k) => k.key == key,
      orElse: () => AttachmentKind.entryChart,
    );
  }
}

/// Single scaling entry or partial exit leg.
class TradeExecutionModel {
  const TradeExecutionModel({
    required this.id,
    required this.tradeId,
    required this.legType,
    required this.price,
    required this.quantity,
    required this.executedAt,
    this.charges = 0,
    this.note,
  });

  final String id;
  final String tradeId;
  final ExecutionLegType legType;
  final double price;
  final double quantity;
  final double charges;
  final DateTime executedAt;
  final String? note;

  ExecutionLeg toMathLeg() =>
      ExecutionLeg(price: price, quantity: quantity, charges: charges);

  TradeExecutionModel copyWith({
    String? id,
    String? tradeId,
    ExecutionLegType? legType,
    double? price,
    double? quantity,
    double? charges,
    DateTime? executedAt,
    String? note,
  }) {
    return TradeExecutionModel(
      id: id ?? this.id,
      tradeId: tradeId ?? this.tradeId,
      legType: legType ?? this.legType,
      price: price ?? this.price,
      quantity: quantity ?? this.quantity,
      charges: charges ?? this.charges,
      executedAt: executedAt ?? this.executedAt,
      note: note ?? this.note,
    );
  }
}

/// Entry/exit chart screenshot attached to a trade.
class TradeAttachmentModel {
  const TradeAttachmentModel({
    required this.id,
    required this.tradeId,
    required this.kind,
    required this.filePath,
    required this.createdAt,
    this.caption,
  });

  final String id;
  final String tradeId;
  final AttachmentKind kind;
  final String filePath;
  final String? caption;
  final DateTime createdAt;

  TradeAttachmentModel copyWith({
    String? id,
    String? tradeId,
    AttachmentKind? kind,
    String? filePath,
    String? caption,
    DateTime? createdAt,
  }) {
    return TradeAttachmentModel(
      id: id ?? this.id,
      tradeId: tradeId ?? this.tradeId,
      kind: kind ?? this.kind,
      filePath: filePath ?? this.filePath,
      caption: caption ?? this.caption,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

/// Custom color-coded tag matching DB `tags` table (Phase 2).
class TagModel {
  const TagModel({
    required this.id,
    required this.name,
    required this.colorHex,
  });

  final String id;
  final String name;
  final String colorHex;

  TagModel copyWith({String? id, String? name, String? colorHex}) {
    return TagModel(
      id: id ?? this.id,
      name: name ?? this.name,
      colorHex: colorHex ?? this.colorHex,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TagModel &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          colorHex == other.colorHex;

  @override
  int get hashCode => Object.hash(id, name, colorHex);
}

/// Rich domain entity for Phase 1 & Phase 2 Trade Logging.
/// Computes weighted averages for scaled entries/partial exits, gross/net P&L,
/// % return, R-multiple, and planned SL/TP outcome automatically.
class TradeRecord {
  TradeRecord({
    required this.id,
    required this.accountId,
    required this.symbol,
    required this.market,
    required this.direction,
    required this.status,
    required this.entryPrice,
    required this.quantity,
    required this.entryAt,
    required this.createdAt,
    required this.updatedAt,
    this.exitPrice,
    this.lotSize,
    this.quoteRate = 1,
    this.stopLoss,
    this.takeProfit,
    this.exitAt,
    this.brokerage = 0,
    this.stt = 0,
    this.gst = 0,
    this.otherCharges = 0,
    this.slippage = 0,
    this.rationale,
    this.notes,
    this.setup,
    List<TradeExecutionModel> executions = const [],
    List<TradeAttachmentModel> attachments = const [],
    List<TagModel> tags = const [],
    this.playbookId,
    this.preMood,
    this.postMood,
    this.disciplineScore,
    List<TradeMistakeLink> mistakes = const [],
    List<TradeChecklistItemModel> checklistItems = const [],
  }) : executions = executions.isEmpty ? const [] : List.unmodifiable(executions),
       attachments = attachments.isEmpty ? const [] : List.unmodifiable(attachments),
       tags = tags.isEmpty ? const [] : List.unmodifiable(tags),
       mistakes = mistakes.isEmpty ? const [] : List.unmodifiable(mistakes),
       checklistItems = checklistItems.isEmpty ? const [] : List.unmodifiable(checklistItems);

  final String id;
  final String accountId;
  final String symbol;
  final TradeMarket market;
  final TradeDirection direction;
  final TradeStatus status;
  final double entryPrice;
  final double? exitPrice;
  final double quantity;
  final double? lotSize;
  final double quoteRate;
  final double? stopLoss;
  final double? takeProfit;
  final DateTime entryAt;
  final DateTime? exitAt;
  final double brokerage;
  final double stt;
  final double gst;
  final double otherCharges;
  final double slippage;
  final String? rationale;
  final String? notes;
  final String? setup;
  final List<TradeExecutionModel> executions;
  final List<TradeAttachmentModel> attachments;
  final List<TagModel> tags;
  final String? playbookId;
  final String? preMood;
  final String? postMood;
  final int? disciplineScore;
  final List<TradeMistakeLink> mistakes;
  final List<TradeChecklistItemModel> checklistItems;
  final DateTime createdAt;
  final DateTime updatedAt;

  late final Set<String> tagIds = Set.unmodifiable(tags.map((t) => t.id));
  late final Set<String> mistakeIds = Set.unmodifiable(mistakes.map((m) => m.mistakeId));

  late final List<TradeExecutionModel> entryLegs = List.unmodifiable(
    executions.where((e) => e.legType == ExecutionLegType.entry),
  );

  late final List<TradeExecutionModel> exitLegs = List.unmodifiable(
    executions.where((e) => e.legType == ExecutionLegType.exit),
  );

  /// Search fields are normalized once per immutable trade revision.
  late final List<String> searchFields = List.unmodifiable([
    symbol.toLowerCase(),
    (notes ?? '').toLowerCase(),
    (rationale ?? '').toLowerCase(),
    (setup ?? '').toLowerCase(),
    market.label.toLowerCase(),
    for (final tag in tags) tag.name.toLowerCase(),
  ]);

  bool get hasScalingLegs => executions.isNotEmpty;

  /// Weighted average entry price derived from entry legs if present.
  late final double avgEntryPrice = _computeAvgEntryPrice();

  double _computeAvgEntryPrice() {
    if (executions.isEmpty) return entryPrice;
    final legs = entryLegs;
    if (legs.isEmpty) return entryPrice;
    final avg = TradeMath.weightedAveragePrice(
      legs.map((e) => e.toMathLeg()).toList(),
    );
    return avg > 0 ? avg : entryPrice;
  }

  /// Weighted average exit price derived from exit legs if present.
  late final double? avgExitPrice = _computeAvgExitPrice();

  double? _computeAvgExitPrice() {
    if (executions.isEmpty) return exitPrice;
    final legs = exitLegs;
    if (legs.isEmpty) return exitPrice;
    final avg = TradeMath.weightedAveragePrice(
      legs.map((e) => e.toMathLeg()).toList(),
    );
    return avg > 0 ? avg : exitPrice;
  }

  /// Total entered quantity across entry legs (falls back to [quantity]).
  late final double totalEntryQty = _computeTotalEntryQty();

  double _computeTotalEntryQty() {
    if (executions.isEmpty) return quantity;
    final legs = entryLegs;
    if (legs.isEmpty) return quantity;
    return TradeMath.totalQuantity(legs.map((e) => e.toMathLeg()).toList());
  }

  /// Total exited quantity across exit legs (or full qty when closed without legs).
  late final double totalExitQty = _computeTotalExitQty();

  double _computeTotalExitQty() {
    if (executions.isEmpty) {
      return status == TradeStatus.closed && exitPrice != null ? quantity : 0;
    }
    final legs = exitLegs;
    if (legs.isNotEmpty) {
      return TradeMath.totalQuantity(legs.map((e) => e.toMathLeg()).toList());
    }
    return status == TradeStatus.closed && exitPrice != null ? quantity : 0;
  }

  /// Quantity still open (positive for open / partially closed trades).
  double get remainingQty {
    final rem = totalEntryQty - totalExitQty;
    return rem > totalEntryQty * 1e-12 ? rem : 0;
  }

  TradeCharges get chargesBreakdown => TradeCharges(
    brokerage: brokerage,
    stt: stt,
    gst: gst,
    otherCharges: otherCharges,
    slippage: slippage,
  );

  /// Sum of itemized charges + any per-leg execution fees.
  late final double totalCharges = _computeTotalCharges();

  double _computeTotalCharges() {
    var legFees = 0.0;
    for (final leg in executions) {
      legFees += leg.charges;
    }
    return chargesBreakdown.total + legFees;
  }

  /// Realized Gross P&L on exited quantity (0 if nothing has been exited yet).
  late final double grossPnl = _computeGrossPnl();

  double _computeGrossPnl() {
    final exited = totalExitQty;
    final avgExit = avgExitPrice;
    if (exited <= 0 || avgExit == null) return 0;
    return quoteRate *
        TradeMath.calculateGrossPnl(
          direction: direction,
          entryPrice: avgEntryPrice,
          exitPrice: avgExit,
          quantity: exited,
        );
  }

  /// Realized Net P&L after all charges.
  late final double netPnl = grossPnl - totalCharges;

  /// Position notional value at entry (`avgEntryPrice * totalEntryQty`).
  double get entryNotional => avgEntryPrice * totalEntryQty * quoteRate;

  /// Percentage return on entered notional value.
  double get returnPct {
    final notional = entryNotional;
    if (notional <= 0) return 0;
    return (netPnl / notional) * 100;
  }

  /// Planned risk in currency based on stop loss distance.
  double? get plannedRisk {
    final sl = stopLoss;
    if (sl == null || totalEntryQty <= 0) return null;
    final perUnit = direction == TradeDirection.long
        ? (avgEntryPrice - sl)
        : (sl - avgEntryPrice);
    final risk = perUnit * totalEntryQty * quoteRate;
    return risk > 0 ? risk : null;
  }

  /// Planned reward in currency based on take profit distance.
  double? get plannedReward {
    final tp = takeProfit;
    if (tp == null || totalEntryQty <= 0) return null;
    final perUnit = direction == TradeDirection.long
        ? (tp - avgEntryPrice)
        : (avgEntryPrice - tp);
    final reward = perUnit * totalEntryQty * quoteRate;
    return reward > 0 ? reward : null;
  }

  /// Planned Risk-Reward ratio (Reward / Risk).
  double? get plannedRr {
    final risk = plannedRisk;
    final reward = plannedReward;
    if (risk == null || reward == null || risk <= 0) return null;
    return reward / risk;
  }

  /// Realized R-multiple on net P&L vs planned SL risk.
  late final double? rMultiple = _computeRMultiple();

  double? _computeRMultiple() {
    if (totalExitQty <= 0 || avgExitPrice == null) return null;
    return TradeMath.calculateRMultiple(
      direction: direction,
      entryPrice: avgEntryPrice,
      stopLoss: stopLoss,
      quantity: totalEntryQty * quoteRate,
      netPnl: netPnl,
    );
  }

  /// Compares actual exit price vs planned SL / TP for quick review badges.
  String get targetOutcomeLabel {
    if (status == TradeStatus.open) {
      return totalExitQty > 0 ? 'Partial Exit' : 'Open';
    }
    final exit = avgExitPrice;
    if (exit == null) return 'Closed';

    final tp = takeProfit;
    final sl = stopLoss;
    final isLong = direction == TradeDirection.long;

    if (tp != null) {
      final hitTp = isLong ? exit >= tp : exit <= tp;
      if (hitTp) return 'Hit Target';
    }
    if (sl != null) {
      final hitSl = isLong ? exit <= sl : exit >= sl;
      if (hitSl) return 'Hit Stop Loss';
    }
    if (tp == null && sl == null) return 'No SL / TP';
    return netPnl >= 0 ? 'Early Profit' : 'Cut Loss';
  }

  /// One realized contribution per exit day. Allocate shared costs by size
  /// and keep each exit's own commission on the date it was charged.
  late final List<TradeRecord> _exitDaySlices = List.unmodifiable(_buildExitDaySlices());

  Iterable<TradeRecord> get byExitDay => _exitDaySlices;

  Iterable<TradeRecord> _buildExitDaySlices() sync* {
    if (executions.isEmpty) {
      yield this;
      return;
    }
    final exits = exitLegs;
    if (exits.isEmpty) {
      yield this;
      return;
    }
    final grouped = <DateTime, List<TradeExecutionModel>>{};
    var shared = totalCharges;
    for (final leg in exits) {
      final d = leg.executedAt.toLocal();
      (grouped[DateTime(d.year, d.month, d.day)] ??= []).add(leg);
      shared -= leg.charges;
    }
    final total = totalExitQty;
    if (total <= 0) return;
    for (final group in grouped.values) {
      double qty = 0, value = 0, fees = 0;
      for (final leg in group) {
        qty += leg.quantity;
        value += leg.price * leg.quantity;
        fees += leg.charges;
      }
      if (qty <= 0) continue;
      yield copyWith(
        entryPrice: avgEntryPrice,
        quantity: qty,
        exitAt: group.last.executedAt,
        exitPrice: value / qty,
        status: TradeStatus.closed,
        executions: const [],
        brokerage: fees + shared * qty / total,
        stt: 0,
        gst: 0,
        otherCharges: 0,
        slippage: 0,
      );
    }
  }

  String get quantitySummary {
    final units = AppFormatters.price(totalEntryQty);
    if (lotSize != null && lotSize! > 0 && market != TradeMarket.crypto) {
      final lots = AppFormatters.price(totalEntryQty / lotSize!);
      return '$lots ${lots == "1" ? "Lot" : "Lots"} ($units)';
    }
    return '$units Qty';
  }

  ClosedTradeSummary? toClosedSummary() {
    if (status != TradeStatus.closed && totalExitQty <= 0) return null;
    return ClosedTradeSummary(
      grossPnl: grossPnl,
      charges: totalCharges,
      rMultiple: rMultiple,
    );
  }

  TradeRecord copyWith({
    String? id,
    String? accountId,
    String? symbol,
    TradeMarket? market,
    TradeDirection? direction,
    TradeStatus? status,
    double? entryPrice,
    double? exitPrice,
    bool clearExitPrice = false,
    double? quantity,
    double? lotSize,
    bool clearLotSize = false,
    double? stopLoss,
    bool clearStopLoss = false,
    double? takeProfit,
    bool clearTakeProfit = false,
    DateTime? entryAt,
    DateTime? exitAt,
    bool clearExitAt = false,
    double? brokerage,
    double? stt,
    double? gst,
    double? otherCharges,
    double? slippage,
    String? rationale,
    String? notes,
    String? setup,
    List<TradeExecutionModel>? executions,
    List<TradeAttachmentModel>? attachments,
    List<TagModel>? tags,
    String? playbookId,
    bool clearPlaybookId = false,
    String? preMood,
    bool clearPreMood = false,
    String? postMood,
    bool clearPostMood = false,
    int? disciplineScore,
    bool clearDisciplineScore = false,
    List<TradeMistakeLink>? mistakes,
    List<TradeChecklistItemModel>? checklistItems,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return TradeRecord(
      id: id ?? this.id,
      accountId: accountId ?? this.accountId,
      symbol: symbol ?? this.symbol,
      market: market ?? this.market,
      direction: direction ?? this.direction,
      status: status ?? this.status,
      entryPrice: entryPrice ?? this.entryPrice,
      exitPrice: clearExitPrice ? null : (exitPrice ?? this.exitPrice),
      quantity: quantity ?? this.quantity,
      quoteRate: quoteRate,
      lotSize: clearLotSize ? null : (lotSize ?? this.lotSize),
      stopLoss: clearStopLoss ? null : (stopLoss ?? this.stopLoss),
      takeProfit: clearTakeProfit ? null : (takeProfit ?? this.takeProfit),
      entryAt: entryAt ?? this.entryAt,
      exitAt: clearExitAt ? null : (exitAt ?? this.exitAt),
      brokerage: brokerage ?? this.brokerage,
      stt: stt ?? this.stt,
      gst: gst ?? this.gst,
      otherCharges: otherCharges ?? this.otherCharges,
      slippage: slippage ?? this.slippage,
      rationale: rationale ?? this.rationale,
      notes: notes ?? this.notes,
      setup: setup ?? this.setup,
      executions: executions ?? this.executions,
      attachments: attachments ?? this.attachments,
      tags: tags ?? this.tags,
      playbookId: clearPlaybookId ? null : (playbookId ?? this.playbookId),
      preMood: clearPreMood ? null : (preMood ?? this.preMood),
      postMood: clearPostMood ? null : (postMood ?? this.postMood),
      disciplineScore: clearDisciplineScore
          ? null
          : (disciplineScore ?? this.disciplineScore),
      mistakes: mistakes ?? this.mistakes,
      checklistItems: checklistItems ?? this.checklistItems,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
