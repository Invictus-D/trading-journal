import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/glass_pill_button.dart';
import 'update_checker.dart';

/// Play Store-ready About, Developer Info, Privacy Policy, Terms & Disclaimer,
/// Data Safety summary, Tech Stack & Open Source Licenses page.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  static const _appName = 'PipSlate';
  static const _version = kAppVersionFull;
  static const _packageName = 'com.app.PipSlate';
  static const _developerName = 'Deepak';
  static const _githubUser = '@Invictus-D';
  static const _repoUrl = 'https://github.com/Invictus-D/PipSlate';

  static const _techStack = <(String, String)>[
    ('Flutter & Dart', 'BSD 3-Clause'),
    ('Riverpod', 'MIT'),
    ('GoRouter', 'BSD 3-Clause'),
    ('Drift (SQLite)', 'MIT'),
    ('fl_chart', 'MIT'),
  ];

  void _copy(BuildContext context, String value, String label) {
    Clipboard.setData(ClipboardData(text: value));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$label copied')),
    );
  }

  void _showPolicySheet(
    BuildContext context, {
    required String title,
    required List<(String, String)> sections,
  }) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) {
        final c = ctx.colors;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          builder: (_, scrollCtrl) => SafeArea(
            top: false,
            child: ListView(
              controller: scrollCtrl,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              children: [
                Text(title, style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 14),
                for (final s in sections) ...[
                  Text(
                    s.$1,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    s.$2,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      color: c.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                GlassPillButton(
                  height: 46,
                  label: 'Close',
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final isLight = Theme.of(context).brightness == Brightness.light;

    return Scaffold(
      appBar: AppBar(title: const Text('About & Legal')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: [
          // Brand header
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
            child: Column(
              children: [
                Container(
                  width: 84,
                  height: 84,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isLight ? Colors.black : c.background,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Image.asset(
                    'assets/images/pipslate_logo.png',
                    fit: BoxFit.contain,
                    cacheWidth: 252,
                    cacheHeight: 252,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  _appName,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: c.textPrimary,
                    letterSpacing: -0.4,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Measure discipline, not luck.',
                  style: TextStyle(fontSize: 13, color: c.textMuted),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: c.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Version $_version • $_packageName',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: c.accent,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Developer section
          _sectionHeader(c, 'DEVELOPER'),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                _InfoRow(
                  icon: Icons.person_outline_rounded,
                  label: 'Developer',
                  value: _developerName,
                  onTap: () => _copy(context, _developerName, 'Developer name'),
                ),
                Divider(height: 1, indent: 56, color: c.border),
                _InfoRow(
                  icon: Icons.code_rounded,
                  label: 'GitHub',
                  value: _githubUser,
                  onTap: () => _copy(context, _repoUrl, 'GitHub repo URL'),
                ),
                Divider(height: 1, indent: 56, color: c.border),
                _InfoRow(
                  icon: Icons.link_rounded,
                  label: 'Source Repository',
                  value: 'Invictus-D/PipSlate',
                  onTap: () => _copy(context, _repoUrl, 'Repository link'),
                ),
                Divider(height: 1, indent: 56, color: c.border),
                const _UpdateCheckRow(),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Legal & Play Store Compliance
          _sectionHeader(c, 'PRIVACY & LEGAL'),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                _NavRow(
                  icon: Icons.privacy_tip_outlined,
                  title: 'Privacy Policy',
                  subtitle: 'Offline-first, zero ads, no tracking',
                  onTap: () => _showPolicySheet(
                    context,
                    title: 'Privacy Policy',
                    sections: const [
                      (
                        '1. Offline-First Storage',
                        'PipSlate stores your trades, accounts, psychology notes, reviews, profile photo, and backups locally on your device using SQLite and app storage.',
                      ),
                      (
                        '2. Optional Cloud Sync & Broker APIs',
                        'Cloud sync (Supabase) and broker connections are strictly opt-in. Credentials you enter are stored encrypted via Android Keystore (flutter_secure_storage).',
                      ),
                      (
                        '3. Permissions Used',
                        '• Gallery / Files: Used only when you choose a profile photo, attach trade chart screenshots, or import/restore CSV, XLSX, JSON, or ZIP backups.\n• Internet: Used only for optional Cloud Sync or read-only broker API fetches.',
                      ),
                      (
                        '4. No Ads & No Third-Party Tracking',
                        'PipSlate does not sell your data, show advertisements, or use third-party analytics trackers.',
                      ),
                      (
                        '5. Data Deletion & Export',
                        'You can export your complete journal anytime (CSV/XLSX/PDF/ZIP/JSON) and permanently delete accounts or wipe local/cloud data from inside the app.',
                      ),
                      (
                        '6. Contact',
                        'Developer: Deepak (GitHub: @Invictus-D)\nRepository: https://github.com/Invictus-D/PipSlate',
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, indent: 56, color: c.border),
                _NavRow(
                  icon: Icons.shield_outlined,
                  title: 'Play Store Data Safety Summary',
                  subtitle: 'How your data is handled & protected',
                  onTap: () => _showPolicySheet(
                    context,
                    title: 'Data Safety Summary',
                    sections: const [
                      (
                        'Data Collected',
                        'None collected by the developer. All journal entries stay on your device unless you connect your own Supabase project.',
                      ),
                      (
                        'Data Shared',
                        'No data is shared with third parties, advertisers, or brokers.',
                      ),
                      (
                        'Encryption',
                        'Optional cloud sync uses HTTPS/TLS. API keys and Supabase credentials are encrypted locally via Android Keystore.',
                      ),
                      (
                        'Deletion Controls',
                        'In-app account deletion, trade deletion, backup wipe, and cloud data deletion are built in.',
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, indent: 56, color: c.border),
                _NavRow(
                  icon: Icons.gavel_outlined,
                  title: 'Terms & Trading Disclaimer',
                  subtitle: 'Not financial advice',
                  onTap: () => _showPolicySheet(
                    context,
                    title: 'Terms of Use & Disclaimer',
                    sections: const [
                      (
                        '1. Personal Journaling Tool',
                        'PipSlate is an analytical and journaling utility designed to help traders review their own performance, discipline, and risk rules.',
                      ),
                      (
                        '2. Not Financial Advice',
                        'Nothing inside PipSlate constitutes investment, trading, tax, or legal advice. Trading Forex, CFDs, Crypto, and derivatives carries substantial risk of loss.',
                      ),
                      (
                        '3. User Responsibility',
                        'Verify all imported broker fills, position sizes, and tax/P&L calculations independently. The software is provided "as is" without warranty.',
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, indent: 56, color: c.border),
                _NavRow(
                  icon: Icons.description_outlined,
                  title: 'Open Source Licenses',
                  subtitle: 'View full third-party license notices',
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: _appName,
                    applicationVersion: _version,
                    applicationLegalese: '© 2026 Deepak (@Invictus-D)',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Tech stack & licenses list
          _sectionHeader(c, 'BUILT WITH & LICENSES'),
          const SizedBox(height: 8),
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              children: [
                for (var i = 0; i < _techStack.length; i++) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _techStack[i].$1,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: c.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            _techStack[i].$2,
                            textAlign: TextAlign.right,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: c.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (i != _techStack.length - 1)
                    Divider(height: 1, color: c.border),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Center(
            child: Text(
              '© 2026 $_developerName ($_githubUser) • Built with Flutter',
              style: TextStyle(fontSize: 11.5, color: c.textMuted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(AppColors c, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.6,
          color: c.textMuted,
        ),
      ),
    );
  }
}

class _UpdateCheckRow extends StatefulWidget {
  const _UpdateCheckRow();

  @override
  State<_UpdateCheckRow> createState() => _UpdateCheckRowState();
}

class _UpdateCheckRowState extends State<_UpdateCheckRow> {
  bool _checking = false;

  Future<void> _onTap() async {
    if (_checking) return;
    setState(() => _checking = true);
    final result = await UpdateCheckerService.checkNow();
    if (!mounted) return;
    setState(() => _checking = false);
    if (result.update != null) {
      await showAppUpdateDialog(
        context,
        result.update!,
        rememberDismiss: false,
      );
      return;
    }
    final message = result.failed
        ? 'Could not check for updates. Check your internet connection.'
        : 'You are on the latest version (v$kAppVersion).';
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListTile(
      leading: Icon(Icons.system_update_rounded, color: c.accent, size: 22),
      title: const Text(
        'Check for Updates',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        'Checks GitHub Releases (v$kAppVersion installed)',
        style: TextStyle(fontSize: 12, color: c.textMuted),
      ),
      trailing: _checking
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(Icons.chevron_right_rounded, color: c.textMuted),
      onTap: _checking ? null : _onTap,
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: c.accent),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: c.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.copy_rounded, size: 14, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 20, color: c.accent),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: c.textMuted),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: c.textMuted),
          ],
        ),
      ),
    );
  }
}
