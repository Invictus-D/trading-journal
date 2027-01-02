import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/theme/app_accent.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../data_io/data_io_screen.dart';
import '../risk/application/risk_controller.dart';
import '../risk/domain/risk_models.dart';
import '../settings/profile_controller.dart';
import '../settings/theme_controller.dart';
import '../splash/splash_screen.dart';
import '../trades/application/trades_controller.dart';

class SetupWizardScreen extends ConsumerStatefulWidget {
  const SetupWizardScreen({super.key});

  @override
  ConsumerState<SetupWizardScreen> createState() => _SetupWizardScreenState();
}

class _SetupWizardScreenState extends ConsumerState<SetupWizardScreen> {
  static const _styles = <(String, String)>[
    ('Scalper', '1m–5m'),
    ('Intraday', '15m–1h'),
    ('Swing', '4h–1D'),
    ('Positional', '1D–1W'),
  ];
  static const _marketTypes = <String, String>{
    'forex': 'Forex',
    'cfd': 'Indices',
    'crypto': 'Crypto',
  };
  static const _perTradeOptions = <double>[0.5, 1.0, 1.5, 2.0];
  static const _dailyCapOptions = <double>[2.0, 3.0, 5.0];
  static const _defaultBrokers = [
    'MetaTrader 5',
    'Interactive Brokers',
    'TradingView',
    'cTrader',
    'Bybit',
    'Binance',
    'Exness',
  ];
  static const _defaultTags = [
    'Opening Range',
    'Pullback',
    'Liquidity Sweep',
    'Mean Reversion',
    'Breakout',
    'VWAP Bounce',
  ];

  // Step 0 = Welcome entry screen; Steps 1..4 = Guided setup flow.
  static final _capitalCharsRegex = RegExp(r'[0-9.,]');
  int _step = 0;
  static const _totalSteps = 4;
  bool _saving = false;
  String? _capitalError;

  final _nameCtrl = TextEditingController();
  final _accountCtrl = TextEditingController(text: 'Main Trading Account');
  final _capitalCtrl = TextEditingController(text: '10000');
  final _customSetupCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  String? _avatarPath;
  String _style = 'Intraday';
  String _marketType = 'forex';
  String _currency = 'USD';
  double _capital = 10000;
  double _dailyLossPct = 3.0;
  double _tradeRiskPct = 1.0;
  bool _lossLockout = true;

  final Set<String> _selectedBrokers = {'MetaTrader 5', 'TradingView'};
  final List<String> _allTags = List<String>.from(_defaultTags);
  final Set<String> _selectedTags = {'Opening Range', 'Pullback'};
  final Set<String> _customTags = {};

  @override
  void dispose() {
    _nameCtrl.dispose();
    _accountCtrl.dispose();
    _capitalCtrl.dispose();
    _customSetupCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _goToStep(int next) {
    setState(() => _step = next);
    if (_scrollCtrl.hasClients) {
      _scrollCtrl.jumpTo(0);
    }
  }

  String _formatMoney(double amount) {
    final rounded = amount.round();
    if (_currency == 'INR') {
      return NumberFormat.currency(
        locale: 'en_IN',
        symbol: '₹',
        decimalDigits: 0,
      ).format(rounded);
    }
    return NumberFormat.currency(
      locale: 'en_US',
      symbol: '\$',
      decimalDigits: 0,
    ).format(rounded);
  }

  String get _displayName {
    final trimmed = _nameCtrl.text.trim();
    return trimmed.isEmpty ? 'Trader' : trimmed;
  }

  String get _firstName {
    final parts = _displayName.split(RegExp(r'\s+'));
    return parts.first;
  }

  String get _initials {
    final trimmed = _nameCtrl.text.trim();
    if (trimmed.isEmpty) return 'PS';
    final parts = trimmed
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.length == 1) {
      return parts.first
          .substring(0, parts.first.length.clamp(1, 2))
          .toUpperCase();
    }
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  int get _maxTradesPerDay {
    if (_tradeRiskPct <= 0) return 1;
    return (_dailyLossPct / _tradeRiskPct).floor().clamp(1, 99);
  }

  Future<void> _pickAvatarFromGallery() async {
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 85,
      );
      if (picked != null && mounted) {
        final permanentPath = await persistAvatarFile(picked.path);
        if (!mounted) return;
        setState(() => _avatarPath = permanentPath);
        _showSnack('Profile photo updated');
      }
    } catch (_) {
      if (mounted) _showSnack('Could not open gallery');
    }
  }

  Future<void> _restoreBackup() async {
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['zip', 'json'],
      );
      if (picked == null) return;
      setState(() => _saving = true);
      final bytes = await picked.readAsBytes();
      await ref
          .read(dataIoServiceProvider)
          .restoreFromBackupBytes(bytes: bytes, fileName: picked.name);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kSetupCompleteKey, true);
      if (!mounted) return;
      _showSnack('Restored ${picked.name}');
      context.go('/home');
    } catch (e) {
      if (mounted) _showSnack('Restore failed: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _addCustomSetup() {
    final name = _customSetupCtrl.text.trim();
    if (name.isEmpty) return;
    final existing = _allTags.firstWhere(
      (t) => t.toLowerCase() == name.toLowerCase(),
      orElse: () => '',
    );
    setState(() {
      if (existing.isNotEmpty) {
        _selectedTags.add(existing);
      } else {
        _allTags.add(name);
        _customTags.add(name);
        _selectedTags.add(name);
      }
      _customSetupCtrl.clear();
    });
  }

  void _toggleCurrency() {
    setState(() {
      _currency = _currency == 'USD' ? 'INR' : 'USD';
    });
  }

  Future<void> _finishAndOpenApp({bool skipWithDefaults = false}) async {
    setState(() => _saving = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kSetupCompleteKey, true);
      if (!skipWithDefaults) {
        await ref.read(traderProfileProvider.notifier).save(
              name: _displayName,
              style: _style,
              avatarPath: _avatarPath,
            );
        await prefs.setStringList(
          'pipslate_selected_brokers',
          _selectedBrokers.toList(),
        );
        await prefs.setStringList(
          'pipslate_selected_tags',
          _selectedTags.toList(),
        );

        await ref.read(bootstrapProvider.future);
        final existingAccounts = await ref
            .read(accountRepositoryProvider)
            .watchAccounts()
            .first;
        final existingPrimary = existingAccounts.isEmpty
            ? null
            : existingAccounts.first;

        final now = DateTime.now().toUtc();
        final accountName = _accountCtrl.text.trim().isEmpty
            ? 'Main Trading Account'
            : _accountCtrl.text.trim();
        final maxTrades = _lossLockout ? _maxTradesPerDay : 99;
        final dailyLossAmount = (_capital * _dailyLossPct) / 100.0;
        final account = AccountModel(
          id: existingPrimary?.id ?? const Uuid().v4(),
          name: accountName,
          broker: _selectedBrokers.isEmpty ? null : _selectedBrokers.first,
          marketType: _marketType,
          currency: _currency,
          startingBalance: _capital < 0 ? 0 : _capital,
          dailyLossLimit: dailyLossAmount,
          dailyLossLimitPct: _dailyLossPct,
          maxTradesPerDay: maxTrades,
          defaultRiskPct: _tradeRiskPct,
          createdAt: existingPrimary?.createdAt ?? now,
          updatedAt: now,
        );
        await ref.read(accountRepositoryProvider).saveAccount(account);
      }
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/home');
      }
    } catch (e) {
      if (mounted) _showSnack('Could not save setup: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final brightness = Theme.of(context).brightness;
    final accent = ref.watch(accentColorProvider);
    final onAccent = accent.onColorFor(brightness);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return PopScope(
      canPop: _step == 0 && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving && _step > 0) {
          _goToStep(_step - 1);
        }
      },
      child: Scaffold(
        backgroundColor: c.background,
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: _step == 0
                ? KeyedSubtree(
                    key: const ValueKey('welcome'),
                    child: _buildWelcome(c, onAccent),
                  )
                : KeyedSubtree(
                    key: const ValueKey('wizard'),
                    child: _buildWizardShell(c, onAccent, accent, reduceMotion),
                  ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Entry Welcome Screen (Step 0)
  // ---------------------------------------------------------------------------

  Widget _buildWelcome(AppColors c, Color onAccent) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
          // Brand row + Offline badge
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c.surfaceElevated,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Image.asset(
                    'assets/images/pipslate_logo.png',
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PIPSLATE',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                        color: c.accent,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Local-First Journal',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.accent.withValues(alpha: 0.25)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.shield_outlined, size: 13, color: c.accent),
                    const SizedBox(width: 5),
                    Text(
                      'Offline',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: c.accent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 28),
          Text(
            'Your calm\ntrading journal.',
            style: TextStyle(
              fontSize: 36,
              fontWeight: FontWeight.w800,
              height: 1.08,
              letterSpacing: -0.9,
              color: c.textPrimary,
            ),
          ),

          const Spacer(),

          // Feature highlights card
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.border),
            ),
            child: Column(
              children: [
                _featureRow(
                  c,
                  icon: Icons.edit_note_rounded,
                  title: '20-Second Logs',
                  subtitle: 'Setups, R-multiples & mood',
                ),
                Divider(height: 1, color: c.border),
                _featureRow(
                  c,
                  icon: Icons.shield_outlined,
                  title: 'Risk Guardrails',
                  subtitle: 'Daily & per-trade loss caps',
                ),
                Divider(height: 1, color: c.border),
                _featureRow(
                  c,
                  icon: Icons.folder_outlined,
                  title: 'Private Backups',
                  subtitle: 'Offline .zip & .json export',
                ),
              ],
            ),
          ),

          const Spacer(),

          // Primary CTA
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : () => _goToStep(1),
              style: FilledButton.styleFrom(
                backgroundColor: c.accent,
                foregroundColor: onAccent,
                minimumSize: const Size.fromHeight(54),
                shape: const StadiumBorder(),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'Get Started',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                  ),
                  SizedBox(width: 8),
                  Icon(Icons.arrow_forward_rounded, size: 18),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Secondary Restore Backup CTA
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: _saving ? null : _restoreBackup,
              style: OutlinedButton.styleFrom(
                backgroundColor: c.surface,
                foregroundColor: c.textPrimary,
                minimumSize: const Size.fromHeight(52),
                side: BorderSide(color: c.border),
                shape: const StadiumBorder(),
              ),
              child: _saving
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: c.accent,
                      ),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.upload_file_outlined,
                          size: 18,
                          color: c.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Restore Backup',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _featureRow(
    AppColors c, {
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: c.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 19, color: c.accent),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 12.5, color: c.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Guided Setup Shell (Steps 1..4)
  // ---------------------------------------------------------------------------

  Widget _buildWizardShell(
    AppColors c,
    Color onAccent,
    AppAccent accent,
    bool reduceMotion,
  ) {
    return Column(
      children: [
        // Top progress header
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: Row(
            children: [
              Semantics(
                button: true,
                label: 'Back',
                child: Material(
                  color: c.surfaceElevated,
                  shape: CircleBorder(side: BorderSide(color: c.border)),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: _saving ? null : () => _goToStep(_step - 1),
                    child: SizedBox(
                      width: 42,
                      height: 42,
                      child: Icon(
                        Icons.arrow_back_rounded,
                        size: 19,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Semantics(
                  label: 'Setup progress',
                  value: 'Step $_step of $_totalSteps',
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: SizedBox(
                      height: 4,
                      child: Stack(
                        children: [
                          Container(color: c.border),
                          FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: (_step / _totalSteps).clamp(0.0, 1.0),
                            child: AnimatedContainer(
                              duration: reduceMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              color: c.accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Text(
                '$_step / $_totalSteps',
                style: tabularStyle(
                  TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),

        // Step content
        Expanded(
          child: SingleChildScrollView(
            controller: _scrollCtrl,
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
            child: AnimatedSwitcher(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              switchInCurve: Curves.easeOutCubic,
              layoutBuilder: (currentChild, previousChildren) => Stack(
                alignment: Alignment.topCenter,
                children: [
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              ),
              child: KeyedSubtree(
                key: ValueKey(_step),
                child: switch (_step) {
                  1 => _buildStep1(c),
                  2 => _buildStep2(c),
                  3 => _buildStep3(c),
                  _ => _buildStep4(c, accent),
                },
              ),
            ),
          ),
        ),

        // Bottom footer
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 22),
          child: _step == _totalSteps
              ? SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _saving ? null : _finishAndOpenApp,
                    style: FilledButton.styleFrom(
                      backgroundColor: c.accent,
                      foregroundColor: onAccent,
                      minimumSize: const Size.fromHeight(54),
                      shape: const StadiumBorder(),
                    ),
                    child: _saving
                        ? SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: onAccent,
                            ),
                          )
                        : const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                'Launch PipSlate',
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              SizedBox(width: 8),
                              Icon(Icons.arrow_forward_rounded, size: 18),
                            ],
                          ),
                  ),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (_step == 1)
                      Text(
                        '1 of $_totalSteps',
                        style: tabularStyle(
                          TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: c.textMuted,
                          ),
                        ),
                      )
                    else
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => _finishAndOpenApp(skipWithDefaults: true),
                        style: TextButton.styleFrom(
                          foregroundColor: c.textMuted,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                        ),
                        child: const Text(
                          'Skip',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    FilledButton(
                      onPressed:
                          _saving || (_step == 2 && _capitalError != null)
                          ? null
                          : () => _goToStep(_step + 1),
                      style: FilledButton.styleFrom(
                        backgroundColor: c.textPrimary,
                        foregroundColor: c.background,
                        minimumSize: const Size(118, 50),
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        shape: const StadiumBorder(),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _step == 3 ? 'Review' : 'Next',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.arrow_forward_rounded, size: 17),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Step 1: Identity
  // ---------------------------------------------------------------------------

  Widget _buildStep1(AppColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _eyebrow(c, 'STEP 01'),
        const SizedBox(height: 12),
        Text(
          'Name your desk.',
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 28),
        _sectionLabel(c, 'DESK NAME'),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: TextField(
                controller: _nameCtrl,
                onChanged: (_) => setState(() {}),
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                  letterSpacing: -0.3,
                ),
                decoration: InputDecoration(
                  hintText: 'Your name',
                  hintStyle: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w600,
                    color: c.textMuted.withValues(alpha: 0.6),
                  ),
                  filled: false,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: UnderlineInputBorder(
                    borderSide: BorderSide(color: c.border, width: 1.5),
                  ),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: c.textPrimary, width: 1.4),
                  ),
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: c.accent, width: 2),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Semantics(
              button: true,
              label: 'Pick profile photo',
              child: GestureDetector(
                onTap: _pickAvatarFromGallery,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: c.accentSoft,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: c.accent.withValues(alpha: 0.45),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _avatarPath != null
                          ? Image.file(
                              File(_avatarPath!),
                              fit: BoxFit.cover,
                              cacheWidth:
                                  (50 * MediaQuery.devicePixelRatioOf(context))
                                      .ceil(),
                              errorBuilder: (_, _, _) => Center(
                                child: Text(
                                  _initials,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    color: c.accent,
                                  ),
                                ),
                              ),
                            )
                          : Center(
                              child: Text(
                                _initials,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: c.accent,
                                ),
                              ),
                            ),
                    ),
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: c.surfaceElevated,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: c.border),
                        ),
                        child: Icon(
                          Icons.photo_camera_outlined,
                          size: 11,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 26),
        _sectionLabel(c, 'STYLE'),
        const SizedBox(height: 10),
        Column(
          children: [
            Row(
              children: [
                Expanded(child: _styleCard(c, _styles[0])),
                const SizedBox(width: 10),
                Expanded(child: _styleCard(c, _styles[1])),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: _styleCard(c, _styles[2])),
                const SizedBox(width: 10),
                Expanded(child: _styleCard(c, _styles[3])),
              ],
            ),
          ],
        ),
        const SizedBox(height: 24),
        _sectionLabel(c, 'MARKET'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in _marketTypes.entries)
              _selectPill(
                c,
                label: entry.value,
                selected: _marketType == entry.key,
                inGroup: true,
                onTap: () => setState(() => _marketType = entry.key),
              ),
          ],
        ),
      ],
    );
  }

  Widget _styleCard(AppColors c, (String, String) item) {
    final (label, timeframe) = item;
    final selected = _style == label;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          onTap: () => setState(() => _style = label),
          child: AnimatedContainer(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
            decoration: BoxDecoration(
              color: selected ? c.accentSoft : c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? c.accent : c.border,
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? c.accent : c.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  timeframe,
                  style: tabularStyle(
                    TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                      color: selected
                          ? c.accent.withValues(alpha: 0.85)
                          : c.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Step 2: Risk Limits
  // ---------------------------------------------------------------------------

  Widget _buildStep2(AppColors c) {
    final tradeRisk = (_capital * _tradeRiskPct) / 100.0;
    final dailyLoss = (_capital * _dailyLossPct) / 100.0;
    final currencySymbol = _currency == 'INR' ? '₹' : '\$';
    String fmtPct(double v) => '${v.toStringAsFixed(1)}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _eyebrow(c, 'STEP 02'),
        const SizedBox(height: 12),
        Text(
          'Set your risk limits.',
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 24),

        // Inline Initial Balance + 1-tap Currency Toggle
        _sectionLabel(c, 'INITIAL BALANCE'),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: _capitalError != null ? c.loss : c.textPrimary,
                width: 1.4,
              ),
            ),
          ),
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                currencySymbol,
                style: tabularStyle(
                  TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: c.textMuted,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  label: 'Initial balance in $_currency',
                  child: TextField(
                    controller: _capitalCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    textInputAction: TextInputAction.done,
                    onTapOutside: (_) => FocusScope.of(context).unfocus(),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(_capitalCharsRegex),
                    ],
                    onChanged: (v) {
                      final clean = v.replaceAll(',', '').trim();
                      if (clean.isEmpty) {
                        setState(() {
                          _capital = 0;
                          _capitalError = null;
                        });
                        return;
                      }
                      final parsed = double.tryParse(clean);
                      setState(() {
                        if (parsed != null && parsed.isFinite && parsed >= 0) {
                          _capital = parsed;
                          _capitalError = null;
                        } else {
                          _capitalError = 'Enter a valid amount';
                        }
                      });
                    },
                    style: tabularStyle(
                      TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                    decoration: InputDecoration(
                      hintText: '10000',
                      hintStyle: tabularStyle(
                        TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          color: c.textMuted.withValues(alpha: 0.5),
                        ),
                      ),
                      filled: false,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Semantics(
                button: true,
                label:
                    'Switch currency to ${_currency == 'USD' ? 'INR' : 'USD'}',
                child: Material(
                  color: c.surfaceElevated,
                  shape: StadiumBorder(side: BorderSide(color: c.border)),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: _toggleCurrency,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _currency,
                            style: tabularStyle(
                              TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: 14,
                            color: c.textMuted,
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
        if (_capitalError != null) ...[
          const SizedBox(height: 6),
          Text(
            _capitalError!,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: c.loss,
            ),
          ),
        ],
        const SizedBox(height: 26),

        // Per trade
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _sectionLabel(c, 'PER TRADE'),
            Text(
              '${_formatMoney(tradeRisk)} (${fmtPct(_tradeRiskPct)})',
              style: tabularStyle(
                TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: c.accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (var i = 0; i < _perTradeOptions.length; i++) ...[
              Expanded(
                child: _selectPill(
                  c,
                  label: fmtPct(_perTradeOptions[i]),
                  selected: _tradeRiskPct == _perTradeOptions[i],
                  borderRadius: 12,
                  centerText: true,
                  inGroup: true,
                  onTap: () =>
                      setState(() => _tradeRiskPct = _perTradeOptions[i]),
                ),
              ),
              if (i < _perTradeOptions.length - 1) const SizedBox(width: 8),
            ],
          ],
        ),

        const SizedBox(height: 24),

        // Daily cap
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _sectionLabel(c, 'DAILY CAP'),
            Text(
              '${_formatMoney(dailyLoss)} (${fmtPct(_dailyLossPct)})',
              style: tabularStyle(
                TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: c.accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            for (var i = 0; i < _dailyCapOptions.length; i++) ...[
              Expanded(
                child: _selectPill(
                  c,
                  label: fmtPct(_dailyCapOptions[i]),
                  selected: _dailyLossPct == _dailyCapOptions[i],
                  borderRadius: 12,
                  centerText: true,
                  inGroup: true,
                  onTap: () =>
                      setState(() => _dailyLossPct = _dailyCapOptions[i]),
                ),
              ),
              if (i < _dailyCapOptions.length - 1) const SizedBox(width: 8),
            ],
          ],
        ),

        const SizedBox(height: 26),

        // Loss Lockout card
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(Icons.lock_outline_rounded, size: 19, color: c.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Loss Lockout',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      'Alert after $_maxTradesPerDay loss${_maxTradesPerDay == 1 ? '' : 'es'}',
                      style: TextStyle(fontSize: 12, color: c.textMuted),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _lossLockout,
                onChanged: (v) => setState(() => _lossLockout = v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Step 3: Brokers & Setups
  // ---------------------------------------------------------------------------

  Widget _buildStep3(AppColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _eyebrow(c, 'STEP 03'),
        const SizedBox(height: 12),
        Text(
          'Pick brokers & setups.',
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.7,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 26),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _sectionLabel(c, 'BROKERS'),
            Text(
              '${_selectedBrokers.length} selected',
              style: tabularStyle(
                TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: c.accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _defaultBrokers.map((broker) {
            final selected = _selectedBrokers.contains(broker);
            return _selectPill(
              c,
              label: broker,
              selected: selected,
              showCheck: selected,
              onTap: () {
                setState(() {
                  if (selected) {
                    _selectedBrokers.remove(broker);
                  } else {
                    _selectedBrokers.add(broker);
                  }
                });
              },
            );
          }).toList(),
        ),

        const SizedBox(height: 26),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _sectionLabel(c, 'SETUPS'),
            Text(
              '${_selectedTags.length} selected',
              style: tabularStyle(
                TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: c.accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: _allTags.map((tag) {
            final selected = _selectedTags.contains(tag);
            final isCustom = _customTags.contains(tag);
            return _selectPill(
              c,
              label: tag,
              selected: selected,
              showCheck: selected,
              onTap: () {
                setState(() {
                  if (selected) {
                    _selectedTags.remove(tag);
                  } else {
                    _selectedTags.add(tag);
                  }
                });
              },
              onRemove: isCustom
                  ? () {
                      setState(() {
                        _allTags.remove(tag);
                        _customTags.remove(tag);
                        _selectedTags.remove(tag);
                      });
                    }
                  : null,
            );
          }).toList(),
        ),

        const SizedBox(height: 22),

        // Inline custom setup input
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _customSetupCtrl,
                onSubmitted: (_) => _addCustomSetup(),
                style: TextStyle(fontSize: 14, color: c.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Custom setup...',
                  hintStyle: TextStyle(color: c.textMuted),
                  filled: false,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: UnderlineInputBorder(
                    borderSide: BorderSide(color: c.border),
                  ),
                  enabledBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: c.border),
                  ),
                  focusedBorder: UnderlineInputBorder(
                    borderSide: BorderSide(color: c.accent, width: 1.6),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              onPressed: _addCustomSetup,
              style: OutlinedButton.styleFrom(
                backgroundColor: c.surfaceElevated,
                foregroundColor: c.textPrimary,
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                side: BorderSide(color: c.border),
                shape: const StadiumBorder(),
              ),
              child: const Text(
                '+ Add',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Step 4: Ready
  // ---------------------------------------------------------------------------

  Widget _buildStep4(AppColors c, AppAccent accent) {
    final brightness = Theme.of(context).brightness;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: c.accentSoft,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_outline_rounded, size: 13, color: c.accent),
              const SizedBox(width: 5),
              Text(
                'READY',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                  color: c.accent,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'All set, $_firstName.',
          style: TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
            color: c.textPrimary,
          ),
        ),
        const SizedBox(height: 24),

        // Summary Card
        Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: c.border),
          ),
          child: Column(
            children: [
              _summaryRow(c, 'Desk', '$_displayName · $_style'),
              Divider(height: 1, color: c.border),
              _summaryRow(
                c,
                'Capital',
                '${_formatMoney(_capital)} $_currency',
                tabular: true,
              ),
              Divider(height: 1, color: c.border),
              _summaryRow(
                c,
                'Risk',
                '${_tradeRiskPct.toStringAsFixed(1)}% / trade · ${_dailyLossPct.toStringAsFixed(1)}% / day',
                valueColor: c.accent,
                tabular: true,
              ),
              Divider(height: 1, color: c.border),
              _summaryRow(
                c,
                'Playbook',
                '${_selectedBrokers.length} broker${_selectedBrokers.length == 1 ? '' : 's'} · ${_selectedTags.length} setup${_selectedTags.length == 1 ? '' : 's'}',
              ),
              Divider(height: 1, color: c.border),
              // Accent swatch selector row
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        accent.label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: c.textMuted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final preset in AppAccent.values) ...[
                          Semantics(
                            button: true,
                            selected: accent == preset,
                            label: preset.label,
                            inMutuallyExclusiveGroup: true,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => ref
                                  .read(accentColorProvider.notifier)
                                  .setAccent(preset),
                              child: Padding(
                                padding: const EdgeInsets.all(5),
                                child: AnimatedContainer(
                                  duration: MediaQuery.disableAnimationsOf(
                                    context,
                                  )
                                      ? Duration.zero
                                      : const Duration(milliseconds: 140),
                                  width: 26,
                                  height: 26,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: preset.colorFor(brightness),
                                    border: Border.all(
                                      color: accent == preset
                                          ? c.textPrimary
                                          : Colors.transparent,
                                      width: 2.2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _summaryRow(
    AppColors c,
    String label,
    String value, {
    Color? valueColor,
    bool tabular = false,
  }) {
    final style = TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w700,
      color: valueColor ?? c.textPrimary,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: c.textMuted,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              style: tabular ? tabularStyle(style) : style,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Shared Atoms
  // ---------------------------------------------------------------------------

  Widget _eyebrow(AppColors c, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.accentSoft,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text.toUpperCase(),
        style: tabularStyle(
          TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.7,
            color: c.accent,
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(AppColors c, String text) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
        color: c.textMuted,
      ),
    );
  }

  Widget _selectPill(
    AppColors c, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
    bool showCheck = false,
    bool centerText = false,
    bool inGroup = false,
    double borderRadius = 999,
    VoidCallback? onRemove,
  }) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: inGroup,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(borderRadius),
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          onTap: onTap,
          child: AnimatedContainer(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 120),
            padding: EdgeInsets.symmetric(
              horizontal: centerText ? 8 : 14,
              vertical: centerText ? 12 : 9,
            ),
            decoration: BoxDecoration(
              color: selected ? c.accentSoft : c.surface,
              borderRadius: BorderRadius.circular(borderRadius),
              border: Border.all(
                color: selected ? c.accent : c.border,
                width: selected ? 1.3 : 1,
              ),
            ),
            child: Row(
              mainAxisSize: centerText ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: centerText
                  ? MainAxisAlignment.center
                  : MainAxisAlignment.start,
              children: [
                if (showCheck) ...[
                  Icon(Icons.check_rounded, size: 14, color: c.accent),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tabularStyle(
                      TextStyle(
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w600,
                        color: selected ? c.accent : c.textPrimary,
                      ),
                    ),
                  ),
                ),
                if (onRemove != null) ...[
                  const SizedBox(width: 4),
                  Semantics(
                    button: true,
                    label: 'Remove $label',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onRemove,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: selected ? c.accent : c.textMuted,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

