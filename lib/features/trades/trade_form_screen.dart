import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/trade_repository.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/color_utils.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/trade_math.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_glass_dropdown.dart';
import '../../core/widgets/blur_pill.dart';
import '../../core/widgets/compact_capsule_switcher.dart';
import '../../core/widgets/glass_pill_button.dart';
import '../../core/widgets/labeled_field.dart';
import '../psychology/application/psychology_controller.dart';
import '../psychology/domain/psychology_models.dart';
import '../risk/application/account_defaults_controller.dart';
import '../risk/application/risk_controller.dart';
import '../risk/domain/risk_models.dart';
import '../risk/widgets/risk_alert_banner.dart';
import '../settings/theme_controller.dart';
import 'application/tags_controller.dart';
import 'application/trades_controller.dart';
import 'domain/trade_models.dart';

/// Quick entry for linear positions. Persist quantities in underlying units.
class TradeFormScreen extends ConsumerStatefulWidget {
  const TradeFormScreen({this.existingTrade, this.prefill, super.key});

  final TradeRecord? existingTrade;
  final TradePrefillArgs? prefill;

  @override
  ConsumerState<TradeFormScreen> createState() => _TradeFormScreenState();
}

class _TradeFormScreenState extends ConsumerState<TradeFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _uuid = const Uuid();

  final _rateCtrl = TextEditingController();
  final _signal = ValueNotifier<int>(0);
  final _symbolFocusNode = FocusNode();
  bool _showSymbolDropdown = false;
  final Map<TradeMarket, List<String>> _sessionPickedSymbols = {};
  late final TextEditingController _symbolCtrl;
  late final TextEditingController _setupCtrl;
  late final TextEditingController _entryPriceCtrl;
  late final TextEditingController _exitPriceCtrl;
  late final TextEditingController _qtyCtrl;
  late final TextEditingController _lotSizeCtrl;
  late final TextEditingController _slCtrl;
  late final TextEditingController _tpCtrl;
  late final TextEditingController _brokerageCtrl;
  late final TextEditingController _sttCtrl;
  late final TextEditingController _gstCtrl;
  late final TextEditingController _otherChargesCtrl;
  late final TextEditingController _slippageCtrl;
  late final TextEditingController _rationaleCtrl;
  late final TextEditingController _notesCtrl;

  late String _tradeId;
  late String _accountId;
  late TradeMarket _market;
  late TradeDirection _direction;
  late TradeStatus _status;
  late DateTime _entryAt;
  DateTime? _exitAt;
  bool _useScalingLegs = false;
  bool _lots = false;
  bool _details = false;
  bool _journal = false;
  bool _psychologyTouched = false;
  bool _showCharges = false;
  bool _isSaving = false;
  final List<String> _addedAttachmentPaths = [];
  final List<String> _removedAttachmentPaths = [];

  late List<TradeExecutionModel> _legs;
  late List<TradeAttachmentModel> _attachments;
  late Set<String> _selectedTagIds;
  String? _playbookId;
  String? _preMood;
  String? _postMood;
  late Map<String, TradeMistakeLink> _selectedMistakes;
  late List<TradeChecklistItemModel> _checklistItems;
  bool _checklistSeeded = false;
  bool _manualDisciplineOverride = false;
  double _disciplineSliderValue = 100;

  bool get _isEditing => widget.existingTrade != null;

  @override
  void initState() {
    super.initState();
    final t = widget.existingTrade;
    final p = t == null ? widget.prefill : null;
    final now = DateTime.now();

    _tradeId = t?.id ?? _uuid.v4();
    _accountId =
        t?.accountId ??
        p?.accountId ??
        ref.read(activeAccountIdProvider) ??
        ref
            .read(accountsStreamProvider)
            .value
            ?.where((a) => a.marketType == 'cfd')
            .firstOrNull
            ?.id ??
        DriftTradeRepository.defaultFnoAccountId;
    final selected = ref
        .read(accountsStreamProvider)
        .value
        ?.where((a) => a.id == _accountId)
        .firstOrNull;
    _market =
        t?.market ?? p?.market ?? TradeMarket.forAccount(selected?.marketType);
    _direction = t?.direction ?? p?.direction ?? TradeDirection.long;
    _status = t?.status ?? (p != null ? TradeStatus.open : TradeStatus.closed);
    _entryAt = t?.entryAt ?? now;
    _exitAt = t?.exitAt ?? ((t == null && p == null) ? now : null);
    _useScalingLegs = t?.hasScalingLegs ?? false;
    _showCharges = (t?.totalCharges ?? 0) > 0;

    _legs = [...(t?.executions ?? const [])];
    _attachments = [...(t?.attachments ?? const [])];
    _selectedTagIds = {...(t?.tagIds ?? const <String>{})};
    _playbookId = t?.playbookId;
    _preMood = t?.preMood;
    _postMood = t?.postMood;
    _selectedMistakes = {
      for (final m in (t?.mistakes ?? const <TradeMistakeLink>[]))
        m.mistakeId: m,
    };
    _checklistItems = [
      ...(t?.checklistItems ?? const <TradeChecklistItemModel>[]),
    ];
    _checklistSeeded = t != null || _checklistItems.isNotEmpty;
    if (t?.disciplineScore != null) {
      final computed = PsychologyEngine.computeDisciplineScore(
        checklist: _checklistItems,
        mistakeCount: _selectedMistakes.length,
      );
      _manualDisciplineOverride = t!.disciplineScore != computed;
      _disciplineSliderValue = t.disciplineScore!.toDouble();
    }

    _rateCtrl.text = _numText(t?.quoteRate ?? p?.quoteRate ?? 1);
    _symbolCtrl = TextEditingController(text: t?.symbol ?? '');
    _symbolFocusNode.addListener(_onSymbolFocusChange);
    _setupCtrl = TextEditingController(text: t?.setup ?? '');
    _entryPriceCtrl = TextEditingController(
      text: _numText(t?.entryPrice ?? p?.entryPrice),
    );
    _exitPriceCtrl = TextEditingController(text: _numText(t?.exitPrice));
    final size = t?.lotSize ?? p?.lotSize;
    final units = t?.quantity ?? p?.quantity;
    _lots = _market != TradeMarket.crypto && size != null && size > 0;
    _qtyCtrl = TextEditingController(
      text: _numText(_lots && units != null ? units / size! : units),
    );
    _lotSizeCtrl = TextEditingController(
      text: _numText(t?.lotSize ?? p?.lotSize),
    );
    _slCtrl = TextEditingController(text: _numText(t?.stopLoss ?? p?.stopLoss));
    _tpCtrl = TextEditingController(
      text: _numText(t?.takeProfit ?? p?.takeProfit),
    );
    _brokerageCtrl = TextEditingController(text: _zeroIfEmpty(t?.brokerage));
    _sttCtrl = TextEditingController(text: _zeroIfEmpty(t?.stt));
    _gstCtrl = TextEditingController(text: _zeroIfEmpty(t?.gst));
    _otherChargesCtrl = TextEditingController(
      text: _zeroIfEmpty(t?.otherCharges),
    );
    _slippageCtrl = TextEditingController(text: _zeroIfEmpty(t?.slippage));
    _rationaleCtrl = TextEditingController(
      text: t?.rationale ?? p?.rationale ?? '',
    );
    _notesCtrl = TextEditingController(text: t?.notes ?? '');

    for (final ctrl in [
      _entryPriceCtrl,
      _exitPriceCtrl,
      _qtyCtrl,
      _lotSizeCtrl,
      _rateCtrl,
      _slCtrl,
      _tpCtrl,
      _brokerageCtrl,
      _sttCtrl,
      _gstCtrl,
      _otherChargesCtrl,
      _slippageCtrl,
    ]) {
      ctrl.addListener(_onFieldChanged);
    }
    _baseline = _snapshot();
  }

  late List<Object?> _baseline;
  List<Object?> _snapshot() => [
    _accountId,
    _market,
    _direction,
    _status,
    _entryAt,
    _exitAt,
    _lots,
    _useScalingLegs,
    for (final c in [
      _symbolCtrl,
      _setupCtrl,
      _entryPriceCtrl,
      _exitPriceCtrl,
      _qtyCtrl,
      _lotSizeCtrl,
      _rateCtrl,
      _slCtrl,
      _tpCtrl,
      _brokerageCtrl,
      _sttCtrl,
      _gstCtrl,
      _otherChargesCtrl,
      _slippageCtrl,
      _rationaleCtrl,
      _notesCtrl,
    ])
      c.text,
    _playbookId,
    _preMood,
    _postMood,
    _manualDisciplineOverride,
    _disciplineSliderValue,
    ..._legs,
    ..._attachments,
    ..._selectedTagIds,
    ..._selectedMistakes.values,
    ..._checklistItems,
  ];
  Future<void> _leaveEditor() async {
    if (_isSaving) return;
    final now = _snapshot();
    final dirty =
        now.length != _baseline.length ||
        now.asMap().entries.any((e) => _baseline[e.key] != e.value);
    if (dirty) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Discard changes?'),
          content: const Text('Your saved trade will stay unchanged.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep editing'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Discard'),
            ),
          ],
        ),
      );
      if (!mounted || discard != true) return;
    }
    final storage = ref.read(screenshotStorageProvider);
    for (final path in _addedAttachmentPaths) {
      await storage.deleteIfExists(path);
    }
    _addedAttachmentPaths.clear();
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/trades');
    }
  }

  void _onFieldChanged() {
    if (mounted) _signal.value++;
  }

  Widget _live(Widget Function(TradeRecord) build) =>
      ValueListenableBuilder<int>(
        valueListenable: _signal,
        builder: (_, _, _) => build(_buildPreviewRecord()),
      );

  void _syncLegs() {
    final entry = _legs.where((l) => l.legType == ExecutionLegType.entry);
    final exit = _legs.where((l) => l.legType == ExecutionLegType.exit);
    if (entry.isNotEmpty) {
      _entryAt = entry
          .map((l) => l.executedAt)
          .reduce((a, b) => a.isBefore(b) ? a : b);
    }
    _exitAt = exit.isEmpty
        ? null
        : exit.map((l) => l.executedAt).reduce((a, b) => a.isAfter(b) ? a : b);
    final trade = _buildPreviewRecord();
    _status = entry.isNotEmpty && exit.isNotEmpty && trade.remainingQty == 0
        ? TradeStatus.closed
        : TradeStatus.open;
  }

  void _message(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    for (final c in [
      _symbolCtrl,
      _setupCtrl,
      _entryPriceCtrl,
      _exitPriceCtrl,
      _qtyCtrl,
      _lotSizeCtrl,
      _rateCtrl,
      _slCtrl,
      _tpCtrl,
      _brokerageCtrl,
      _sttCtrl,
      _gstCtrl,
      _otherChargesCtrl,
      _slippageCtrl,
      _rationaleCtrl,
      _notesCtrl,
    ]) {
      c.dispose();
    }
    _symbolFocusNode.removeListener(_onSymbolFocusChange);
    _symbolFocusNode.dispose();
    _signal.dispose();
    super.dispose();
  }

  void _onSymbolFocusChange() {
    if (!mounted) return;
    if (!_symbolFocusNode.hasFocus && _showSymbolDropdown) {
      setState(() => _showSymbolDropdown = false);
    }
  }

  void _applySymbol(String symbol, List<AccountItem> accounts) {
    final normalized = symbol.trim().toUpperCase();
    final currentNormalized = _symbolCtrl.text.trim().toUpperCase();
    if (currentNormalized != normalized && _lots && widget.prefill == null) {
      _lotSizeCtrl.clear();
    }
    if (normalized.isNotEmpty) {
      final list = _sessionPickedSymbols.putIfAbsent(_market, () => []);
      list.remove(normalized);
      list.insert(0, normalized);
      if (list.length > 6) {
        list.removeRange(6, list.length);
      }
    }
    _symbolCtrl.value = TextEditingValue(
      text: normalized,
      selection: TextSelection.collapsed(offset: normalized.length),
    );
    if (widget.prefill == null) {
      _resetRate(normalized, accounts);
    }
    setState(() => _showSymbolDropdown = false);
    _symbolFocusNode.unfocus();
  }

  ({List<String> recentChips, List<String> catalog}) _symbolsForMarket(
    List<TradeRecord> trades,
  ) {
    final recentChips = <String>[];
    final catalog = <String>[];
    final recentSeen = <String>{};
    final catalogSeen = <String>{};
    for (final sym in _sessionPickedSymbols[_market] ?? const <String>[]) {
      if (recentChips.length < 6 && recentSeen.add(sym)) {
        recentChips.add(sym);
      }
      if (catalogSeen.add(sym)) catalog.add(sym);
    }
    for (final trade in trades) {
      if (trade.market != _market) continue;
      final sym = trade.symbol.trim().toUpperCase();
      if (sym.isEmpty) continue;
      if (recentChips.length < 6 && recentSeen.add(sym)) {
        recentChips.add(sym);
      }
      if (catalogSeen.add(sym)) catalog.add(sym);
    }
    for (final shortcut in _market.shortcuts) {
      if (recentChips.length < 6 && recentSeen.add(shortcut)) {
        recentChips.add(shortcut);
      }
    }
    for (final sym in _market.popularSymbols) {
      if (catalogSeen.add(sym)) catalog.add(sym);
    }
    final ordered = <String>[];
    final orderedSeen = <String>{};
    for (final sym in recentChips) {
      if (orderedSeen.add(sym)) ordered.add(sym);
    }
    for (final sym in catalog) {
      if (orderedSeen.add(sym)) ordered.add(sym);
    }
    return (recentChips: recentChips, catalog: ordered);
  }

  String _numText(double? v) {
    if (v == null || v == 0) return '';
    return v % 1 == 0 ? v.toStringAsFixed(0) : v.toString();
  }

  String _zeroIfEmpty(double? v) => (v == null || v == 0) ? '' : _numText(v);

  double _parse(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0;

  double? _parseOpt(TextEditingController c) {
    final s = c.text.trim();
    if (s.isEmpty) return null;
    return double.tryParse(s);
  }

  double get _units => _parse(_qtyCtrl) * (_lots ? _parse(_lotSizeCtrl) : 1);

  String? _quote(String raw) => RegExp(
    r'(USDT|USDC|USD|EUR|JPY|GBP|AUD|CAD|CHF|NZD|INR)$',
  ).firstMatch(raw.toUpperCase().replaceAll('/', '').trim())?.group(0);

  void _resetRate(String symbol, List<AccountItem> accounts) {
    final currency = accounts
        .where((a) => a.id == _accountId)
        .firstOrNull
        ?.currency;
    final quote = _quote(symbol);
    _rateCtrl.text = quote == null || quote == currency ? '1' : '';
  }

  void _selectMarket(TradeMarket next, List<AccountItem> accounts) {
    if (_market == next || _isEditing || _useScalingLegs) return;
    final match = accounts.where((a) => a.marketType == next.key).firstOrNull;
    setState(() {
      if (match != null && widget.prefill == null) _accountId = match.id;
      _legs.clear();
      _market = next;
      _symbolCtrl.clear();
      _showSymbolDropdown = false;
      if (_lots) {
        _qtyCtrl.text = _numText(_units);
      }
      if (widget.prefill == null) _rateCtrl.text = '1';
      _lots = false;
      _lotSizeCtrl.clear();
    });
  }

  // Share the same controllers and validator with keyboard entry, prefill and edit.
  Future<void> _openPad(TextEditingController initial) async {
    FocusScope.of(context).unfocus();
    final fields = <TextEditingController, String>{
      _entryPriceCtrl: 'Entry price',
      if (_status == TradeStatus.closed) _exitPriceCtrl: 'Exit price',
      _qtyCtrl: _lots
          ? 'Lots'
          : _market == TradeMarket.crypto
          ? 'Coin quantity'
          : 'Units',
      if (_lots) _lotSizeCtrl: 'Units per lot',
    };
    var selected = initial;
    var replace = true;
    final save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, update) {
          final c = context.colors;
          void key(String value) {
            final raw = selected.text;
            var next = replace ? '' : raw;
            if (value == '⌫') {
              next = raw.isEmpty ? '' : raw.substring(0, raw.length - 1);
            } else if (value == 'C') {
              next = '';
            } else {
              if (value == '.' && next.contains('.')) {
                return;
              }
              if (value == '.' && next.isEmpty) {
                next = '0';
              }
              if (next.length >= 24) {
                return;
              }
              next += value;
            }
            selected.value = TextEditingValue(
              text: next,
              selection: TextSelection.collapsed(offset: next.length),
            );
            update(() {
              replace = false;
            });
          }

          final record = _buildPreviewRecord();
          final valid =
              record.avgEntryPrice > 0 &&
              (record.avgExitPrice ?? 0) > 0 &&
              record.totalEntryQty > 0 &&
              record.quoteRate.isFinite &&
              record.quoteRate > 0;
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          () {
                            final sym = _symbolCtrl.text.trim();
                            final side = _direction == TradeDirection.long
                                ? 'Buy'
                                : 'Sell';
                            return sym.isEmpty ? side : '$sym · $side';
                          }(),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(sheet),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                  Text(fields[selected]!, style: TextStyle(color: c.textMuted)),
                  FittedBox(
                    child: Text(
                      selected.text.isEmpty ? '0' : selected.text,
                      style: tabularStyle(
                        const TextStyle(
                          fontSize: 40,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  if (valid)
                    Text(
                      'Net P&L  ${AppFormatters.amount(record.netPnl, showSign: true)}',
                      style: TextStyle(
                        color: c.pnlColor(record.netPnl),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final pair in fields.entries)
                        ChoiceChip(
                          showCheckmark: false,
                          selected: pair.key == selected,
                          label: Text(pair.value),
                          onSelected: (_) => update(() {
                            selected = pair.key;
                            replace = true;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  for (final line in ['123', '456', '789', '.0⌫'])
                    Row(
                      children: [
                        for (final digit in line.split(''))
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: TextButton(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 52),
                                  foregroundColor: c.textPrimary,
                                  backgroundColor: c.background,
                                  textStyle: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 22,
                                  ),
                                ),
                                onPressed: () => key(digit),
                                onLongPress: digit == '⌫'
                                    ? () => key('C')
                                    : null,
                                child: Text(digit),
                              ),
                            ),
                          ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: GlassPillButton(
                      label: _isEditing ? 'Update' : 'Save',
                      onPressed: () => Navigator.pop(sheet, true),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (save == true && mounted && !_isSaving) {
      await _save();
    }
  }

  Widget _number(TextEditingController ctrl, String label) {
    return LabeledField(
      label: label,
      child: TextFormField(
        key: ObjectKey(ctrl),
        controller: ctrl,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textInputAction: TextInputAction.next,
        decoration: const InputDecoration(hintText: '0.00'),
        validator: (text) {
          final value = double.tryParse(text?.trim() ?? '');
          if (value == null || !value.isFinite || value <= 0) {
            return 'Enter a positive number';
          }
          if (ctrl == _qtyCtrl &&
              (!_units.isFinite ||
                  (_lots && _parse(_lotSizeCtrl) > 0 && _units == 0))) {
            return 'Check size';
          }
          return null;
        },
      ),
    );
  }

  TradeRecord _buildPreviewRecord() {
    final now = DateTime.now();
    return TradeRecord(
      id: _tradeId,
      accountId: _accountId,
      symbol: _symbolCtrl.text.trim().isEmpty
          ? 'PREVIEW'
          : _symbolCtrl.text.trim().toUpperCase(),
      market: _market,
      direction: _direction,
      status: _status,
      entryPrice: _parse(_entryPriceCtrl),
      exitPrice: !_useScalingLegs && _status == TradeStatus.closed
          ? _parseOpt(_exitPriceCtrl)
          : null,
      quoteRate: _parse(_rateCtrl),
      quantity: _units,
      lotSize: _lots ? _parseOpt(_lotSizeCtrl) : null,
      stopLoss: _parseOpt(_slCtrl),
      takeProfit: _parseOpt(_tpCtrl),
      entryAt: _entryAt,
      exitAt: _useScalingLegs
          ? _exitAt
          : (_status == TradeStatus.closed ? (_exitAt ?? now) : null),
      brokerage: _parse(_brokerageCtrl),
      stt: _parse(_sttCtrl),
      gst: _parse(_gstCtrl),
      otherCharges: _parse(_otherChargesCtrl),
      slippage: _parse(_slippageCtrl),
      rationale: _emptyToNull(_rationaleCtrl.text),
      notes: _emptyToNull(_notesCtrl.text),
      setup: _emptyToNull(_setupCtrl.text),
      executions: _useScalingLegs ? _legs : const [],
      attachments: _attachments,
      tags: () {
        final merged = <String, TagModel>{
          for (final tag in (widget.existingTrade?.tags ?? const <TagModel>[]))
            tag.id: tag,
          for (final tag
              in (ref.read(tagsStreamProvider).value ?? const <TagModel>[]))
            tag.id: tag,
        };
        return _selectedTagIds
            .map((id) => merged[id])
            .whereType<TagModel>()
            .toList();
      }(),
      playbookId: _playbookId,
      preMood: _preMood,
      postMood: _postMood,
      disciplineScore: !_psychologyTouched
          ? widget.existingTrade?.disciplineScore
          : _manualDisciplineOverride
          ? _disciplineSliderValue.round()
          : PsychologyEngine.computeDisciplineScore(
              checklist: _checklistItems,
              mistakeCount: _selectedMistakes.length,
            ),
      mistakes: _selectedMistakes.values.toList(),
      checklistItems: _checklistItems,
      createdAt: widget.existingTrade?.createdAt ?? now,
      updatedAt: now,
    );
  }

  String? _emptyToNull(String text) {
    final trimmed = text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _pickDateTime({required bool isEntry}) async {
    final initial = isEntry ? _entryAt : (_exitAt ?? _entryAt);
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2015),
      lastDate: DateTime(2035),
    );
    if (pickedDate == null || !mounted) return;

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (!mounted) return;

    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime?.hour ?? initial.hour,
      pickedTime?.minute ?? initial.minute,
    );

    setState(() {
      if (isEntry) {
        _entryAt = combined;
      } else {
        _exitAt = combined;
      }
    });
  }

  void _toggleScalingMode(bool enabled) {
    setState(() {
      if (!enabled && _legs.isNotEmpty) {
        final t = _buildPreviewRecord();
        if (t.totalExitQty > 0 && t.remainingQty > 0) {
          _message('Keep multiple fills for a partially closed position.');
          return;
        }
        if (widget.existingTrade?.hasScalingLegs == true ||
            _legs.length > 2 ||
            _legs.any(
              (l) =>
                  l.charges != 0 ||
                  l.note != null && !l.note!.startsWith('Initial '),
            )) {
          _message(
            'Remove extra fills and fees before switching to single entry.',
          );
          return;
        }
        _entryPriceCtrl.text = _numText(t.avgEntryPrice);
        _exitPriceCtrl.text = _numText(t.avgExitPrice);
        _qtyCtrl.text = _numText(
          _lots && _parse(_lotSizeCtrl) > 0
              ? t.totalEntryQty / _parse(_lotSizeCtrl)
              : t.totalEntryQty,
        );
        _legs.clear();
      }
      _useScalingLegs = enabled;
      if (enabled && _legs.isEmpty) {
        final ePrice = _parse(_entryPriceCtrl);
        final qty = _units;
        if (ePrice > 0 && qty > 0) {
          _legs.add(
            TradeExecutionModel(
              id: _uuid.v4(),
              tradeId: _tradeId,
              legType: ExecutionLegType.entry,
              price: ePrice,
              quantity: qty,
              executedAt: _entryAt,
              note: 'Initial entry',
            ),
          );
        }
        final xPrice = _parseOpt(_exitPriceCtrl);
        if (_status == TradeStatus.closed && xPrice != null && qty > 0) {
          _legs.add(
            TradeExecutionModel(
              id: _uuid.v4(),
              tradeId: _tradeId,
              legType: ExecutionLegType.exit,
              price: xPrice,
              quantity: qty,
              executedAt: _exitAt ?? DateTime.now(),
              note: 'Initial exit',
            ),
          );
        }
      }
    });
  }

  Future<void> _openLegDialog(ExecutionLegType legType) async {
    final priceCtrl = TextEditingController();
    final qtyCtrl = TextEditingController();
    final feeCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var when = legType == ExecutionLegType.entry ? _entryAt : DateTime.now();

    final added = await showDialog<TradeExecutionModel>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text('Add ${legType.label} Leg'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LabeledField(
                      label: 'Execution Price',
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
                      label: 'Quantity in units',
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
                      label: 'Leg Charges (optional)',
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
                        decoration: const InputDecoration(
                          hintText: 'e.g. Partial TP1',
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () async {
                          final d = await showDatePicker(
                            context: ctx,
                            initialDate: when,
                            firstDate: DateTime(2015),
                            lastDate: DateTime(2035),
                          );
                          if (d == null || !ctx.mounted) return;
                          final t = await showTimePicker(
                            context: ctx,
                            initialTime: TimeOfDay.fromDateTime(when),
                          );
                          if (!ctx.mounted) return;
                          setDialogState(() {
                            when = DateTime(
                              d.year,
                              d.month,
                              d.day,
                              t?.hour ?? when.hour,
                              t?.minute ?? when.minute,
                            );
                          });
                        },
                        icon: const Icon(Icons.schedule_rounded, size: 16),
                        label: Text(AppFormatters.dateTime(when)),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final p = double.tryParse(priceCtrl.text.trim()) ?? 0;
                    final q = double.tryParse(qtyCtrl.text.trim()) ?? 0;
                    if (!p.isFinite || !q.isFinite || p <= 0 || q <= 0) return;
                    Navigator.of(dialogCtx).pop(
                      TradeExecutionModel(
                        id: _uuid.v4(),
                        tradeId: _tradeId,
                        legType: legType,
                        price: p,
                        quantity: q,
                        charges: double.tryParse(feeCtrl.text.trim()) ?? 0,
                        executedAt: when,
                        note: _emptyToNull(noteCtrl.text),
                      ),
                    );
                  },
                  child: const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );

    Future<void>.delayed(const Duration(milliseconds: 300), () {
      priceCtrl.dispose();
      qtyCtrl.dispose();
      feeCtrl.dispose();
      noteCtrl.dispose();
    });

    if (added != null && mounted) {
      setState(() {
        _legs.add(added);
        _syncLegs();
      });
    }
  }

  Future<void> _addScreenshot(AttachmentKind kind) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from Gallery'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Capture Photo'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    try {
      final path = await ref
          .read(screenshotStorageProvider)
          .pickAndSave(source: source);
      if (path == null || !mounted) return;

      _addedAttachmentPaths.add(path);
      setState(() {
        _attachments.add(
          TradeAttachmentModel(
            id: _uuid.v4(),
            tradeId: _tradeId,
            kind: kind,
            filePath: path,
            createdAt: DateTime.now(),
          ),
        );
      });
    } catch (e) {
      if (mounted) _message('Could not attach screenshot. $e');
    }
  }

  Future<void> _save() async {
    if (!_isEditing &&
        (ref.read(accountsStreamProvider).value?.isEmpty ?? true)) {
      _message('Wait for accounts to load or add an account.');
      return;
    }
    if (_isSaving || !_formKey.currentState!.validate()) return;
    if (!_parse(_rateCtrl).isFinite || _parse(_rateCtrl) <= 0) {
      _message('Check the conversion rate.');
      return;
    }
    for (final ctrl in [
      _slCtrl,
      _tpCtrl,
      _brokerageCtrl,
      _sttCtrl,
      _gstCtrl,
      _otherChargesCtrl,
      _slippageCtrl,
    ]) {
      if (ctrl.text.trim().isEmpty) continue;
      final n = _parseOpt(ctrl);
      if (n == null ||
          !n.isFinite ||
          n < 0 ||
          ((ctrl == _slCtrl || ctrl == _tpCtrl) && n == 0)) {
        setState(() {
          _details = true;
          _showCharges = true;
        });
        _message('Check the stop, target and fees.');
        return;
      }
    }
    if (_useScalingLegs) {
      _syncLegs();
      final ordered = [..._legs]
        ..sort((a, b) {
          final cmp = a.executedAt.compareTo(b.executedAt);
          if (cmp != 0) return cmp;
          return a.legType.index.compareTo(b.legType.index);
        });
      double open = 0, entered = 0;
      for (final leg in ordered) {
        if (leg.legType == ExecutionLegType.entry) {
          entered += leg.quantity;
          open += leg.quantity;
        } else {
          open -= leg.quantity;
        }
        if (open < -entered * 1e-12 ||
            !leg.charges.isFinite ||
            leg.charges < 0) {
          _message('Check fill times, exit units and fees.');
          return;
        }
      }
    }
    if (_status == TradeStatus.closed &&
        (_exitAt ?? DateTime.now()).isBefore(_entryAt)) {
      setState(() => _details = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Exit time must follow entry time.')),
      );
      return;
    }

    if (_useScalingLegs) {
      final hasEntry = _legs.any((l) => l.legType == ExecutionLegType.entry);
      if (!hasEntry) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Add at least one Entry leg in scaling mode.'),
          ),
        );
        return;
      }
    }

    if (!_isEditing) {
      final lockEnabled = ref.read(lockOnBreachProvider);
      final riskStatus = ref.read(riskStatusForAccountProvider(_accountId));
      if (lockEnabled &&
          riskStatus != null &&
          riskStatus.level == DailyRiskLevel.breached) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Daily Risk Limit Breached'),
            content: Text(
              '${riskStatus.summaryMessage}\n\n'
              'Are you sure you want to log another trade today?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: context.colors.loss,
                ),
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Log Anyway'),
              ),
            ],
          ),
        );
        if (proceed != true || !mounted) return;
      }
    }

    setState(() => _isSaving = true);
    try {
      final record = _buildPreviewRecord();
      await ref.read(tradesActionsProvider).save(record);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_isEditing ? 'Trade updated' : 'Trade logged')),
      );
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/trades');
      }
    } catch (e) {
      if (mounted) _message('Could not save trade. $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final liveAccounts = ref.watch(accountsStreamProvider).value;
    final accounts = liveAccounts != null
        ? liveAccounts
              .map(
                (a) => AccountItem(
                  id: a.id,
                  name: a.name,
                  marketType: a.marketType,
                  broker: a.broker,
                  currency: a.currency,
                  startingBalance: a.startingBalance,
                ),
              )
              .toList()
        : (ref.watch(bootstrapProvider).value ?? const <AccountItem>[]);
    if (!_isEditing &&
        accounts.isNotEmpty &&
        !accounts.any((a) => a.id == _accountId)) {
      final wasUntouched = _snapshot().asMap().entries.every(
        (e) => e.key == 0 || _baseline[e.key] == e.value,
      );
      _accountId =
          accounts.where((a) => a.marketType == _market.key).firstOrNull?.id ??
          accounts.first.id;
      if (wasUntouched && _baseline.isNotEmpty) {
        _baseline[0] = _accountId;
      }
    }
    final riskStatus = ref.watch(riskStatusForAccountProvider(_accountId));
    final preview = _buildPreviewRecord();
    final blur = ref.watch(dockBlurProvider);

    final page = Scaffold(
      extendBody: true,
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Trade' : 'Log Trade'),
        actions: [
          if (!_useScalingLegs)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Tooltip(
                message: 'Price keypad',
                child: BlurPill(
                  elevated: true,
                  showBorder: true,
                  padding: EdgeInsets.zero,
                  backgroundColor: Theme.of(context).brightness == Brightness.dark
                      ? (c.background == Colors.black
                            ? c.surface
                            : const Color(0xFF171A21))
                      : c.surface,
                  borderColor: Theme.of(context).brightness == Brightness.dark
                      ? c.border.withValues(alpha: 0.9)
                      : c.border,
                  onTap: _isSaving ? null : () => _openPad(_entryPriceCtrl),
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(
                      Icons.dialpad_rounded,
                      color: c.textPrimary,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              c.background.withValues(alpha: 0),
              c.background,
              c.background,
            ],
            stops: const [0.0, 0.34, 1.0],
          ),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(16, 18, 16, 14),
          child: Row(
            children: [
              Expanded(
                child: GlassPillButton.secondary(
                  height: 48,
                  label: 'Cancel',
                  onPressed: _isSaving ? null : _leaveEditor,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassPillButton(
                  height: 48,
                  label: _isEditing ? 'Update' : 'Save',
                  isLoading: _isSaving,
                  onPressed: _isSaving || (accounts.isEmpty && !_isEditing)
                      ? null
                      : _save,
                ),
              ),
            ],
          ),
        ),
      ),
      body: Form(
        key: _formKey,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 92),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_isEditing && accounts.isEmpty && liveAccounts != null)
                ListTile(
                  title: const Text('Add an account to start logging'),
                  trailing: const Icon(Icons.arrow_forward_rounded),
                  onTap: () => context.push('/accounts'),
                ),
              if (!_isEditing &&
                  riskStatus != null &&
                  riskStatus.level != DailyRiskLevel.safe) ...[
                RiskAlertBanner(
                  status: riskStatus,
                  onTap: () => context.push('/accounts'),
                ),
                const SizedBox(height: 12),
              ],

              if (_isEditing || _useScalingLegs)
                Text(
                  _market.label,
                  style: Theme.of(context).textTheme.titleMedium,
                )
              else
                CompactCapsuleSwitcher<TradeMarket>(
                  height: 38,
                  useBlur: blur,
                  elevated: true,
                  showBorder: true,
                  segments: [
                    for (final market in TradeMarket.supported)
                      CapsuleSegment(value: market, label: market.label),
                  ],
                  selected: _market,
                  onChanged: (v) => _selectMarket(v, accounts),
                ),
              const SizedBox(height: 12),
              LabeledField(
                label: 'Symbol',
                child: Builder(
                  builder: (context) {
                    final recentTrades =
                        ref.watch(allTradesStreamProvider).value ??
                        const <TradeRecord>[];
                    final symbolData = _symbolsForMarket(recentTrades);
                    final recentChips = symbolData.recentChips;
                    final catalog = symbolData.catalog;
                    final reduceMotion = MediaQuery.disableAnimationsOf(
                      context,
                    );

                    return ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _symbolCtrl,
                      builder: (context, value, _) {
                        final query = value.text.trim().toUpperCase();
                        final matches = query.isEmpty
                            ? const <String>[]
                            : [
                                ...catalog.where((s) => s.startsWith(query)),
                                ...catalog.where(
                                  (s) =>
                                      !s.startsWith(query) && s.contains(query),
                                ),
                              ].take(5).toList();
                        final hasExact = catalog.contains(query);
                        final showDropdown =
                            !_isEditing &&
                            _showSymbolDropdown &&
                            query.isNotEmpty;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextFormField(
                              controller: _symbolCtrl,
                              focusNode: _symbolFocusNode,
                              textCapitalization: TextCapitalization.characters,
                              autocorrect: false,
                              onTap: () {
                                if (!_isEditing &&
                                    _symbolCtrl.text.trim().isNotEmpty) {
                                  setState(() => _showSymbolDropdown = true);
                                }
                              },
                              onChanged: (v) {
                                if (widget.prefill == null) {
                                  _resetRate(v, accounts);
                                }
                                if (_lots &&
                                    !_isEditing &&
                                    widget.prefill == null) {
                                  _lotSizeCtrl.clear();
                                }
                                final shouldShow =
                                    !_isEditing && v.trim().isNotEmpty;
                                if (shouldShow != _showSymbolDropdown) {
                                  setState(
                                    () => _showSymbolDropdown = shouldShow,
                                  );
                                }
                              },
                              onFieldSubmitted: (_) {
                                if (_showSymbolDropdown) {
                                  setState(() => _showSymbolDropdown = false);
                                }
                              },
                              textInputAction: TextInputAction.next,
                              decoration: InputDecoration(
                                hintText:
                                    'Search or enter symbol (e.g. ${_market.shortcuts.firstOrNull ?? 'XAUUSD'})',
                                prefixIcon: const Icon(Icons.search_rounded),
                                suffixIcon: value.text.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: 'Clear symbol',
                                        icon: const Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                        ),
                                        onPressed: () {
                                          _symbolCtrl.clear();
                                          if (_lots &&
                                              !_isEditing &&
                                              widget.prefill == null) {
                                            _lotSizeCtrl.clear();
                                          }
                                          if (widget.prefill == null) {
                                            _resetRate('', accounts);
                                          }
                                          if (_showSymbolDropdown) {
                                            setState(
                                              () => _showSymbolDropdown = false,
                                            );
                                          }
                                          _symbolFocusNode.requestFocus();
                                        },
                                      ),
                              ),
                              validator: (s) => s == null || s.trim().isEmpty
                                  ? 'Choose or type a symbol'
                                  : null,
                            ),
                            if (showDropdown) ...[
                              const SizedBox(height: 6),
                              TextFieldTapRegion(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: c.surface,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: c.border),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          12,
                                          9,
                                          12,
                                          5,
                                        ),
                                        child: Text(
                                          'MATCHING SYMBOLS',
                                          style: TextStyle(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.7,
                                            color: c.textMuted,
                                          ),
                                        ),
                                      ),
                                      for (final sym in matches)
                                        Semantics(
                                          button: true,
                                          child: Material(
                                            color: Colors.transparent,
                                            child: InkWell(
                                              onTap: () =>
                                                  _applySymbol(sym, accounts),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 13,
                                                    ),
                                                child: Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment
                                                          .spaceBetween,
                                                  children: [
                                                    Text(
                                                      sym,
                                                      style: TextStyle(
                                                        fontSize: 13.5,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: c.textPrimary,
                                                      ),
                                                    ),
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                            vertical: 2,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color:
                                                            c.surfaceElevated,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              999,
                                                            ),
                                                      ),
                                                      child: Text(
                                                        _market.label,
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: c.textMuted,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (!hasExact)
                                        Semantics(
                                          button: true,
                                          child: Material(
                                            color: c.accentSoft,
                                            child: InkWell(
                                              onTap: () =>
                                                  _applySymbol(query, accounts),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 14,
                                                    ),
                                                child: Row(
                                                  children: [
                                                    Icon(
                                                      Icons.add_rounded,
                                                      size: 17,
                                                      color: c.accent,
                                                    ),
                                                    const SizedBox(width: 6),
                                                    Expanded(
                                                      child: Text(
                                                        'Use "$query" as custom symbol',
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: c.accent,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            if (!_isEditing && recentChips.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Text(
                                'Recent & Popular',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: c.textMuted,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextFieldTapRegion(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      for (
                                        var i = 0;
                                        i < recentChips.length;
                                        i++
                                      ) ...[
                                        if (i > 0) const SizedBox(width: 6),
                                        Builder(
                                          builder: (_) {
                                            final symbol = recentChips[i];
                                            final selected = query == symbol;
                                            return Semantics(
                                              button: true,
                                              selected: selected,
                                              child: Material(
                                                color: Colors.transparent,
                                                child: InkWell(
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        999,
                                                      ),
                                                  onTap: () => _applySymbol(
                                                    symbol,
                                                    accounts,
                                                  ),
                                                  child: AnimatedContainer(
                                                    duration: reduceMotion
                                                        ? Duration.zero
                                                        : const Duration(
                                                            milliseconds: 120,
                                                          ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 14,
                                                          vertical: 9,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: selected
                                                          ? c.accentSoft
                                                          : c.surfaceElevated,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            999,
                                                          ),
                                                      border: Border.all(
                                                        color: selected
                                                            ? c.accent
                                                            : c.border,
                                                        width: selected
                                                            ? 1.2
                                                            : 1,
                                                      ),
                                                    ),
                                                    child: Text(
                                                      symbol,
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight: selected
                                                            ? FontWeight.w700
                                                            : FontWeight.w600,
                                                        color: selected
                                                            ? c.accent
                                                            : c.textSecondary,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              CompactCapsuleSwitcher<TradeDirection>(
                height: 40,
                useBlur: blur,
                elevated: true,
                showBorder: true,
                segments: [
                  CapsuleSegment(
                    icon: Icons.north_east_rounded,
                    value: TradeDirection.long,
                    label: 'Buy / Long',
                    activeColor: c.profit,
                    activeBackgroundColor: c.profitSoft,
                  ),
                  CapsuleSegment(
                    icon: Icons.south_east_rounded,
                    value: TradeDirection.short,
                    label: 'Sell / Short',
                    activeColor: c.loss,
                    activeBackgroundColor: c.lossSoft,
                  ),
                ],
                selected: _direction,
                onChanged: (v) => setState(() => _direction = v),
              ),
              const SizedBox(height: 8),
              CompactCapsuleSwitcher<TradeStatus>(
                height: 38,
                useBlur: blur,
                elevated: true,
                showBorder: true,
                segments: const [
                  CapsuleSegment(value: TradeStatus.open, label: 'Open'),
                  CapsuleSegment(value: TradeStatus.closed, label: 'Closed'),
                ],
                selected: _status,
                onChanged: _useScalingLegs
                    ? null
                    : (v) => setState(() => _status = v),
              ),
              const SizedBox(height: 12),
              if (!_useScalingLegs) ...[
                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _number(_entryPriceCtrl, 'Entry price')),
                      if (_status == TradeStatus.closed) ...[
                        const SizedBox(width: 10),
                        Expanded(child: _number(_exitPriceCtrl, 'Exit price')),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: _number(
                          _qtyCtrl,
                          _lots
                              ? 'Lot size'
                              : _market == TradeMarket.crypto
                              ? 'Coin quantity'
                              : 'Quantity',
                        ),
                      ),
                      if (_market == TradeMarket.forex ||
                          _market == TradeMarket.cfd) ...[
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 124,
                          child: CompactCapsuleSwitcher<bool>(
                            height: 48,
                            useBlur: blur,
                            elevated: true,
                            showBorder: true,
                            segments: const [
                              CapsuleSegment(value: false, label: 'Units'),
                              CapsuleSegment(value: true, label: 'Lots'),
                            ],
                            selected: _lots,
                            onChanged: (v) => setState(() {
                              final size = _parse(_lotSizeCtrl);
                              final units = _units;
                              _lots = v;
                              if (size > 0) {
                                _qtyCtrl.text = _numText(
                                  _lots ? units / size : units,
                                );
                              }
                            }),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                AnimatedSize(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _lots
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 6,
                              children: [
                                for (final size in [
                                  '0.01',
                                  '0.05',
                                  '0.10',
                                  '0.20',
                                ])
                                  ActionChip(
                                    label: Text(size),
                                    onPressed: () {
                                      _qtyCtrl.text = size;
                                    },
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _number(_lotSizeCtrl, 'Units per lot (from broker)'),
                            _live(
                              (_) => _units > 0
                                  ? Text('${AppFormatters.price(_units)} units')
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        )
                      : const SizedBox.shrink(),
                ),
              ] else ...[
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _openLegDialog(ExecutionLegType.entry),
                        icon: Icon(
                          Icons.add_circle_outline_rounded,
                          color: c.profit,
                          size: 18,
                        ),
                        label: const Text('Entry Leg'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _openLegDialog(ExecutionLegType.exit),
                        icon: Icon(
                          Icons.remove_circle_outline_rounded,
                          color: c.loss,
                          size: 18,
                        ),
                        label: const Text('Exit Leg'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_legs.isEmpty)
                  Text(
                    'No execution legs added yet. Add entry & partial exit legs.',
                    style: TextStyle(fontSize: 12, color: c.textMuted),
                  )
                else ...[
                  for (var i = 0; i < _legs.length; i++) ...[
                    _LegRowTile(
                      leg: _legs[i],
                      onDelete: () => setState(() {
                        _legs.removeAt(i);
                        _syncLegs();
                      }),
                    ),
                    const SizedBox(height: 6),
                  ],
                  const Divider(height: 18),
                  Text(
                    'Avg Entry: ${AppFormatters.price(preview.avgEntryPrice)}'
                    '  •  Avg Exit: ${preview.avgExitPrice == null ? "—" : AppFormatters.price(preview.avgExitPrice!)}'
                    '  •  Open Qty: ${AppFormatters.price(preview.remainingQty)}',
                    style: tabularStyle(
                      TextStyle(fontSize: 12, color: c.textSecondary),
                    ),
                  ),
                ],
              ],

              const SizedBox(height: 12),
              if (accounts.isNotEmpty)
                LabeledField(
                  label: 'Account',
                  child: AppGlassDropdown<String>(
                    key: ValueKey(_accountId),
                    initialValue: _accountId,
                    isExpanded: true,
                    items: [
                      if (!accounts.any((a) => a.id == _accountId))
                        DropdownMenuItem(
                          value: _accountId,
                          child: const Text('Original account'),
                        ),
                      for (final a in accounts)
                        DropdownMenuItem(
                          value: a.id,
                          child: Text('${a.name} · ${a.currency}'),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null && v != _accountId) {
                        setState(() {
                          _accountId = v;
                          _resetRate(_symbolCtrl.text, accounts);
                          if (!_isEditing) {
                            final defs = ref.read(accountDefaultsProvider)[v];
                            if (defs?.defaultLotSize != null &&
                                _lotSizeCtrl.text.trim().isEmpty) {
                              _lotSizeCtrl.text = _numText(defs!.defaultLotSize);
                            }
                            if (defs?.defaultCommission != null &&
                                _brokerageCtrl.text.trim().isEmpty) {
                              _brokerageCtrl.text = _numText(
                                defs!.defaultCommission,
                              );
                            }
                          }
                        });
                      }
                    },
                  ),
                ),
              const SizedBox(height: 10),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _symbolCtrl,
                builder: (_, value, _) {
                  final currency =
                      accounts
                          .where((a) => a.id == _accountId)
                          .firstOrNull
                          ?.currency ??
                      '';
                  final quote = _quote(value.text);
                  if ((quote == null || quote == currency) &&
                      _rateCtrl.text == '1') {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: LabeledField(
                      label: '${quote ?? "Quote"} → $currency rate',
                      child: TextFormField(
                        controller: _rateCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          helperText:
                              'Account currency per quote unit. Verify with your broker.',
                        ),
                      ),
                    ),
                  );
                },
              ),
              _live(
                (preview) =>
                    preview.quoteRate.isFinite &&
                        preview.quoteRate > 0 &&
                        preview.totalEntryQty > 0 &&
                        preview.avgEntryPrice > 0 &&
                        preview.totalExitQty > 0 &&
                        (preview.avgExitPrice ?? 0) > 0
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _LivePreviewBanner(trade: preview),
                      )
                    : const SizedBox.shrink(),
              ),
              AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      leading: Icon(Icons.tune_rounded, color: c.textSecondary),
                      title: const Text(
                        'Trade details',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'Time, SL / TP, fees & partial exits',
                        style: TextStyle(fontSize: 12.5, color: c.textMuted),
                      ),
                      trailing: Icon(
                        _details ? Icons.expand_less : Icons.expand_more,
                        color: c.textMuted,
                      ),
                      onTap: () => setState(() => _details = !_details),
                    ),
                    if (!_details)
                      const Divider(height: 1, indent: 56, endIndent: 16),
                    if (_details)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Divider(height: 1),
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Multiple fills (units)'),
                              value: _useScalingLegs,
                              onChanged: _toggleScalingMode,
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: _DateButton(
                                    label: 'Entry Time',
                                    value: AppFormatters.dateTime(_entryAt),
                                    onTap: () => _pickDateTime(isEntry: true),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _DateButton(
                                    label: 'Exit Time',
                                    value: _exitAt == null
                                        ? 'Not exited'
                                        : AppFormatters.dateTime(_exitAt!),
                                    onTap: () => _pickDateTime(isEntry: false),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            // Stop Loss & Target Tracking.
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Stop Loss & Target',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                ),
                                _live(
                                  (t) => Text(
                                    t.plannedRr == null
                                        ? ''
                                        : '1 : ${t.plannedRr!.toStringAsFixed(2)}',
                                    style: TextStyle(
                                      color: c.accent,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: LabeledField(
                                    label: 'Stop loss',
                                    child: TextFormField(
                                      controller: _slCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                      decoration: const InputDecoration(
                                        hintText: 'Optional',
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: LabeledField(
                                    label: 'Target',
                                    child: TextFormField(
                                      controller: _tpCtrl,
                                      keyboardType:
                                          const TextInputType.numberWithOptions(
                                            decimal: true,
                                          ),
                                      decoration: const InputDecoration(
                                        hintText: 'Optional',
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            _live(
                              (t) => t.plannedRisk == null
                                  ? const SizedBox.shrink()
                                  : Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        'Risk ${AppFormatters.amount(t.plannedRisk!)}   •   Reward ${t.plannedReward == null ? "—" : AppFormatters.amount(t.plannedReward!)}',
                                      ),
                                    ),
                            ),
                            const SizedBox(height: 14),
                            // Charges Breakdown (collapsible).
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () =>
                                  setState(() => _showCharges = !_showCharges),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Fees',
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleMedium,
                                      ),
                                    ),
                                    _live(
                                      (t) => Text(
                                        AppFormatters.amount(t.totalCharges),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      _showCharges
                                          ? Icons.expand_less_rounded
                                          : Icons.expand_more_rounded,
                                      color: c.textMuted,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (_showCharges) ...[
                              const SizedBox(height: 10),
                              LabeledField(
                                label: 'Commission / trading fees',
                                child: TextFormField(
                                  controller: _brokerageCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: const InputDecoration(
                                    hintText: '0.00',
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              LabeledField(
                                label: 'Other costs / funding paid',
                                child: TextFormField(
                                  controller: _otherChargesCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: const InputDecoration(
                                    hintText: '0.00',
                                  ),
                                ),
                              ),
                              if (_sttCtrl.text.isNotEmpty ||
                                  _gstCtrl.text.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                LabeledField(
                                  label: 'STT',
                                  child: TextFormField(
                                    controller: _sttCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      hintText: '0.00',
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                LabeledField(
                                  label: 'GST',
                                  child: TextFormField(
                                    controller: _gstCtrl,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      hintText: '0.00',
                                    ),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              LabeledField(
                                label: 'Slippage',
                                child: TextFormField(
                                  controller: _slippageCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  decoration: const InputDecoration(
                                    hintText: '0.00',
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (_details) const Divider(height: 1),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      leading: Icon(
                        Icons.menu_book_outlined,
                        color: c.textSecondary,
                      ),
                      title: const Text(
                        'Journal',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        'Notes, screenshots, tags & psychology',
                        style: TextStyle(fontSize: 12.5, color: c.textMuted),
                      ),
                      trailing: Icon(
                        _journal ? Icons.expand_less : Icons.expand_more,
                        color: c.textMuted,
                      ),
                      onTap: () => setState(() {
                        _journal = !_journal;
                      }),
                    ),
                  ],
                ),
              ),
              if (_journal) ...[
                const SizedBox(height: 12),
                LabeledField(
                  label: 'Setup / Playbook tag (optional)',
                  child: TextFormField(
                    controller: _setupCtrl,
                    decoration: const InputDecoration(
                      hintText: 'e.g. ORB Breakout, Pullback',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Trade Rationale & Notes.
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Rationale & Notes',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      LabeledField(
                        label: 'Trade Rationale',
                        child: TextFormField(
                          controller: _rationaleCtrl,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            hintText: 'Why did you take this trade?',
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      LabeledField(
                        label: 'Execution / Post-Trade Notes',
                        child: TextFormField(
                          controller: _notesCtrl,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            hintText: 'What happened? Anything to improve?',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                // Chart Screenshots.
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Chart Screenshots',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _addScreenshot(AttachmentKind.entryChart),
                              icon: const Icon(
                                Icons.add_photo_alternate_outlined,
                                size: 18,
                              ),
                              label: const Text('Entry Chart'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _addScreenshot(AttachmentKind.exitChart),
                              icon: const Icon(
                                Icons.add_photo_alternate_outlined,
                                size: 18,
                              ),
                              label: const Text('Exit Chart'),
                            ),
                          ),
                        ],
                      ),
                      if (_attachments.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 92,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: _attachments.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 10),
                            itemBuilder: (context, idx) {
                              final att = _attachments[idx];
                              final file = File(att.filePath);
                              return Stack(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Container(
                                      width: 120,
                                      height: 92,
                                      color: c.surfaceElevated,
                                      child: Image.file(
                                        file,
                                        cacheWidth: 480,
                                        errorBuilder: (_, error, _) => error is FileSystemException
                                            ? Center(child: Text(att.kind.label,
                                                style: TextStyle(fontSize: 11, color: c.textMuted)))
                                            : const Icon(Icons.broken_image_outlined),
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 4,
                                    right: 4,
                                    child: InkWell(
                                      onTap: () {
                                        final removed = _attachments[idx];
                                        setState(
                                          () => _attachments.removeAt(idx),
                                        );
                                        if (_addedAttachmentPaths.remove(
                                          removed.filePath,
                                        )) {
                                          ref
                                              .read(screenshotStorageProvider)
                                              .deleteIfExists(removed.filePath);
                                        } else {
                                          _removedAttachmentPaths.add(
                                            removed.filePath,
                                          );
                                        }
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.all(3),
                                        decoration: const BoxDecoration(
                                          color: Colors.black54,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.close_rounded,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Custom Tags (Phase 2).
                Builder(
                  builder: (context) {
                    final tags =
                        ref.watch(tagsStreamProvider).value ??
                        const <TagModel>[];
                    return AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Tags',
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () => context.push('/tags'),
                                icon: const Icon(Icons.edit_outlined, size: 15),
                                label: const Text('Manage'),
                              ),
                            ],
                          ),
                          if (tags.isEmpty)
                            Text(
                              'No custom tags yet. Tap Manage to create tags.',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.textMuted,
                              ),
                            )
                          else
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: tags.map((tag) {
                                final color = parseHexColor(tag.colorHex);
                                final selected = _selectedTagIds.contains(
                                  tag.id,
                                );
                                return FilterChip(
                                  avatar: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: color,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  label: Text(tag.name),
                                  selected: selected,
                                  onSelected: (_) {
                                    setState(() {
                                      if (!_selectedTagIds.add(tag.id)) {
                                        _selectedTagIds.remove(tag.id);
                                      }
                                    });
                                  },
                                );
                              }).toList(),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),

                // Psychology, Playbook, Checklist & Mistakes (Phase 5).
                Builder(
                  builder: (context) {
                    final playbooks =
                        ref.watch(playbooksStreamProvider).value ??
                        const <PlaybookModel>[];
                    final mistakes =
                        ref.watch(mistakesStreamProvider).value ??
                        const <MistakeModel>[];
                    final templatesAsync = ref.watch(
                      checklistTemplatesStreamProvider,
                    );
                    if (!_checklistSeeded && templatesAsync.hasValue) {
                      final templates =
                          templatesAsync.value ??
                          const <ChecklistTemplateModel>[];
                      ChecklistTemplateModel? defaultTpl;
                      for (final tpl in templates) {
                        if (tpl.isDefault) {
                          defaultTpl = tpl;
                          break;
                        }
                      }
                      defaultTpl ??= templates.isNotEmpty
                          ? templates.first
                          : null;
                      if (defaultTpl != null) {
                        final beforeSeed = _snapshot();
                        final wasUntouched =
                            beforeSeed.length == _baseline.length &&
                            beforeSeed.asMap().entries.every(
                              (e) => _baseline[e.key] == e.value,
                            );
                        _checklistItems = [
                          for (var i = 0; i < defaultTpl.items.length; i++)
                            TradeChecklistItemModel(
                              id: _uuid.v4(),
                              tradeId: _tradeId,
                              label: defaultTpl.items[i].label,
                              isChecked: false,
                              sortOrder: i,
                            ),
                        ];
                        if (wasUntouched) {
                          _baseline = _snapshot();
                        }
                      }
                      _checklistSeeded = true;
                    }

                    final autoScore = PsychologyEngine.computeDisciplineScore(
                      checklist: _checklistItems,
                      mistakeCount: _selectedMistakes.length,
                    );
                    final effectiveScore = _manualDisciplineOverride
                        ? _disciplineSliderValue.round()
                        : autoScore;

                    final validPlaybookValue =
                        playbooks.any((pb) => pb.id == _playbookId)
                        ? _playbookId
                        : null;

                    return AppCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Psychology & Playbook',
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () => context.push('/psychology'),
                                icon: const Icon(
                                  Icons.psychology_outlined,
                                  size: 15,
                                ),
                                label: const Text('Analytics'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          // Playbook selector.
                          LabeledField(
                            label: 'Linked Playbook (optional)',
                            child: AppGlassDropdown<String?>(
                              isExpanded: true,
                              initialValue: validPlaybookValue,
                              items: [
                                const DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text('None'),
                                ),
                                ...playbooks.map(
                                  (pb) => DropdownMenuItem<String?>(
                                    value: pb.id,
                                    child: Text(pb.name),
                                  ),
                                ),
                              ],
                              onChanged: (v) => setState(() {
                                _playbookId = v;
                                if (v != null &&
                                    _setupCtrl.text.trim().isEmpty) {
                                  for (final pb in playbooks) {
                                    if (pb.id == v) {
                                      _setupCtrl.text = pb.name;
                                      break;
                                    }
                                  }
                                }
                              }),
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Pre-trade Mood.
                          Text(
                            'Pre-Trade Mood',
                            style: TextStyle(fontSize: 12, color: c.textMuted),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: MoodOptions.preTrade.map((mood) {
                              final selected = _preMood == mood;
                              return ChoiceChip(
                                label: Text(mood),
                                selected: selected,
                                onSelected: (_) => setState(() {
                                  _psychologyTouched = true;
                                  _preMood = selected ? null : mood;
                                }),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),

                          // Post-trade Mood.
                          Text(
                            'Post-Trade Mood',
                            style: TextStyle(fontSize: 12, color: c.textMuted),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: MoodOptions.postTrade.map((mood) {
                              final selected = _postMood == mood;
                              return ChoiceChip(
                                label: Text(mood),
                                selected: selected,
                                onSelected: (_) => setState(() {
                                  _psychologyTouched = true;
                                  _postMood = selected ? null : mood;
                                }),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 14),

                          // Pre-trade rule checklist.
                          if (_checklistItems.isNotEmpty) ...[
                            Text(
                              'Pre-Trade Checklist',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.textMuted,
                              ),
                            ),
                            const SizedBox(height: 4),
                            for (var i = 0; i < _checklistItems.length; i++)
                              CheckboxListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                                title: Text(
                                  _checklistItems[i].label,
                                  style: const TextStyle(fontSize: 13),
                                ),
                                value: _checklistItems[i].isChecked,
                                onChanged: (checked) {
                                  setState(() {
                                    _psychologyTouched = true;
                                    _checklistItems[i] = _checklistItems[i]
                                        .copyWith(isChecked: checked ?? false);
                                  });
                                },
                              ),
                            const SizedBox(height: 10),
                          ],

                          // Mistake tags.
                          Text(
                            'Mistakes Flagged',
                            style: TextStyle(fontSize: 12, color: c.textMuted),
                          ),
                          const SizedBox(height: 6),
                          if (mistakes.isEmpty)
                            Text(
                              'No mistake tags available. Add them in Psychology > Manage.',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.textMuted,
                              ),
                            )
                          else ...[
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: mistakes.map((m) {
                                final selected = _selectedMistakes.containsKey(
                                  m.id,
                                );
                                final color = parseHexColor(m.colorHex);
                                return FilterChip(
                                  avatar: Container(
                                    width: 9,
                                    height: 9,
                                    decoration: BoxDecoration(
                                      color: color,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  label: Text(m.name),
                                  selected: selected,
                                  onSelected: (_) {
                                    setState(() {
                                      _psychologyTouched = true;
                                      if (selected) {
                                        _selectedMistakes.remove(m.id);
                                      } else {
                                        _selectedMistakes[m.id] =
                                            TradeMistakeLink(
                                              mistakeId: m.id,
                                              name: m.name,
                                              colorHex: m.colorHex,
                                            );
                                      }
                                    });
                                  },
                                );
                              }).toList(),
                            ),
                            if (_selectedMistakes.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              for (final link in _selectedMistakes.values)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${link.name} cost: '
                                          '${link.estimatedCost == null ? 'Auto (from loss)' : AppFormatters.amount(link.estimatedCost!)}',
                                          style: tabularStyle(
                                            TextStyle(
                                              fontSize: 12,
                                              color: c.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                      TextButton(
                                        style: TextButton.styleFrom(
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        onPressed: () async {
                                          final ctrl = TextEditingController(
                                            text: link.estimatedCost == null
                                                ? ''
                                                : _numText(link.estimatedCost),
                                          );
                                          final ok = await showDialog<bool>(
                                            context: context,
                                            builder: (dialogCtx) => AlertDialog(
                                              title: Text(
                                                'Estimated Cost: ${link.name}',
                                              ),
                                              content: LabeledField(
                                                label: 'Cost (blank = auto)',
                                                child: TextField(
                                                  controller: ctrl,
                                                  keyboardType:
                                                      const TextInputType.numberWithOptions(
                                                        decimal: true,
                                                      ),
                                                  decoration:
                                                      const InputDecoration(
                                                        hintText: 'Auto',
                                                      ),
                                                ),
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed: () => Navigator.of(
                                                    dialogCtx,
                                                  ).pop(false),
                                                  child: const Text('Cancel'),
                                                ),
                                                FilledButton(
                                                  onPressed: () => Navigator.of(
                                                    dialogCtx,
                                                  ).pop(true),
                                                  child: const Text('Set'),
                                                ),
                                              ],
                                            ),
                                          );
                                          final raw = ctrl.text.trim();
                                          Future<void>.delayed(
                                            const Duration(milliseconds: 300),
                                            ctrl.dispose,
                                          );
                                          if (ok != true || !mounted) return;
                                          final parsed = raw.isEmpty
                                              ? null
                                              : double.tryParse(raw);
                                          setState(() {
                                            _selectedMistakes[link.mistakeId] =
                                                TradeMistakeLink(
                                                  mistakeId: link.mistakeId,
                                                  name: link.name,
                                                  colorHex: link.colorHex,
                                                  estimatedCost: parsed,
                                                );
                                          });
                                        },
                                        child: const Text('Set cost'),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ],
                          const Divider(height: 22),

                          // Discipline score (Auto or Manual Override).
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Discipline Score',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: c.textPrimary,
                                  ),
                                ),
                              ),
                              Text(
                                '$effectiveScore / 100',
                                style: tabularStyle(
                                  TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: effectiveScore >= 80
                                        ? c.profit
                                        : effectiveScore >= 60
                                        ? c.warning
                                        : c.loss,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          SwitchListTile.adaptive(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              _manualDisciplineOverride
                                  ? 'Manual override (auto: $autoScore)'
                                  : 'Auto-calculated from checklist & mistakes',
                              style: TextStyle(
                                fontSize: 12,
                                color: c.textMuted,
                              ),
                            ),
                            value: _manualDisciplineOverride,
                            onChanged: (v) {
                              setState(() {
                                _psychologyTouched = true;
                                _manualDisciplineOverride = v;
                                if (v) {
                                  _disciplineSliderValue = autoScore.toDouble();
                                }
                              });
                            },
                          ),
                          if (_manualDisciplineOverride)
                            Slider(
                              value: _disciplineSliderValue.clamp(0, 100),
                              min: 0,
                              max: 100,
                              divisions: 20,
                              activeColor: c.accent,
                              onChanged: (v) => setState(() {
                                _psychologyTouched = true;
                                _disciplineSliderValue = v;
                              }),
                            ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 14),
              ],
            ],
          ),
        ),
      ),
    );
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _leaveEditor();
      },
      child: page,
    );
  }
}

class _LivePreviewBanner extends StatelessWidget {
  const _LivePreviewBanner({required this.trade});

  final TradeRecord trade;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final net = trade.netPnl;
    final r = trade.rMultiple;

    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'NET P&L · ACCOUNT CURRENCY',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: c.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  AppFormatters.amount(net, showSign: true),
                  style: tabularStyle(
                    TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: c.pnlColor(net),
                    ),
                  ),
                ),
                Text(
                  'Gross ${AppFormatters.amount(trade.grossPnl, showSign: true)}'
                  '  •  Fees ${AppFormatters.amount(trade.totalCharges)}',
                  style: tabularStyle(
                    TextStyle(fontSize: 11, color: c.textMuted),
                  ),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: c.pnlSoftColor(net),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  AppFormatters.pct(trade.returnPct, showSign: true),
                  style: tabularStyle(
                    TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: c.pnlColor(net),
                    ),
                  ),
                ),
              ),
              if (r != null) ...[
                const SizedBox(height: 4),
                Text(
                  AppFormatters.rMultiple(r),
                  style: tabularStyle(
                    TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.pnlColor(r),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _LegRowTile extends StatelessWidget {
  const _LegRowTile({required this.leg, required this.onDelete});

  final TradeExecutionModel leg;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isEntry = leg.legType == ExecutionLegType.entry;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: c.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: isEntry ? c.profitSoft : c.lossSoft,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              isEntry ? 'IN' : 'OUT',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: isEntry ? c.profit : c.loss,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${AppFormatters.price(leg.quantity)} @ ${AppFormatters.price(leg.price)}'
              '${leg.note != null ? ' • ${leg.note}' : ''}',
              style: tabularStyle(const TextStyle(fontSize: 13)),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: onDelete,
            icon: Icon(Icons.close_rounded, size: 16, color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

class _DateButton extends StatelessWidget {
  const _DateButton({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: c.surfaceElevated,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 11, color: c.textMuted)),
            const SizedBox(height: 2),
            Text(
              value,
              style: tabularStyle(
                TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
