import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_colors.dart';

const String kAppVersion = String.fromEnvironment(
  'PIPSLATE_APP_VERSION',
  defaultValue: '1.0.0',
);
const String kAppBuild = String.fromEnvironment(
  'PIPSLATE_APP_BUILD',
  defaultValue: '1',
);
const String kAppVersionFull = '$kAppVersion+$kAppBuild';

const String _kLatestReleaseApi =
    'https://api.github.com/repos/Invictus-D/PipSlate/releases/latest';
const String _kLastCheckKey = 'pipslate_update_last_check_ms';
const String _kDismissedTagKey = 'pipslate_update_dismissed_tag';
const Duration _kAutoCheckCooldown = Duration(hours: 12);
const Duration _kRequestTimeout = Duration(seconds: 8);

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.tagName,
    required this.releaseUrl,
    required this.downloadUrl,
    required this.notes,
    this.publishedAt,
  });

  final String tagName;
  final String releaseUrl;
  final String downloadUrl;
  final String notes;
  final DateTime? publishedAt;
}

/// Returns `true` when [latestTag] (e.g. `v1.1.0`) is strictly newer than
/// [currentVersion] (e.g. `1.0.0`).
bool isNewerAppVersion(String latestTag, String currentVersion) {
  List<int> parseParts(String raw) {
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first
        .split('-')
        .first;
    final segments = cleaned.split('.');
    return [
      for (final seg in segments) int.tryParse(seg) ?? 0,
    ];
  }

  final latest = parseParts(latestTag);
  final current = parseParts(currentVersion);
  final len = latest.length > current.length ? latest.length : current.length;
  for (var i = 0; i < len; i++) {
    final l = i < latest.length ? latest[i] : 0;
    final c = i < current.length ? current[i] : 0;
    if (l != c) return l > c;
  }
  return false;
}

class UpdateCheckResult {
  const UpdateCheckResult({this.update, this.failed = false});

  final AppUpdateInfo? update;
  final bool failed;
}

/// Lightweight, offline-safe GitHub Releases update checker (zero extra deps).
class UpdateCheckerService {
  const UpdateCheckerService._();

  /// Checks GitHub Releases immediately, ignoring cooldown and dismissed tags.
  static Future<UpdateCheckResult> checkNow() async {
    final client = HttpClient()..connectionTimeout = _kRequestTimeout;
    try {
      final request = await client
          .getUrl(Uri.parse(_kLatestReleaseApi))
          .timeout(_kRequestTimeout);
      request.headers.set(HttpHeaders.userAgentHeader, 'PipSlate/$kAppVersion');
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      final response = await request.close().timeout(_kRequestTimeout);
      if (response.statusCode != HttpStatus.ok) {
        return const UpdateCheckResult(failed: true);
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(_kRequestTimeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return const UpdateCheckResult(failed: true);
      }
      if (decoded['draft'] == true || decoded['prerelease'] == true) {
        return const UpdateCheckResult();
      }
      final tagName = decoded['tag_name']?.toString().trim() ?? '';
      final releaseUrl = decoded['html_url']?.toString().trim() ?? '';
      bool isHttps(String u) => Uri.tryParse(u)?.scheme == 'https';
      if (tagName.isEmpty || releaseUrl.isEmpty || !isHttps(releaseUrl)) {
        return const UpdateCheckResult(failed: true);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kLastCheckKey, DateTime.now().millisecondsSinceEpoch);

      if (!isNewerAppVersion(tagName, kAppVersion)) {
        return const UpdateCheckResult();
      }

      String downloadUrl = releaseUrl;
      final assets = decoded['assets'];
      if (assets is List) {
        String? universalUrl;
        String? anyApkUrl;
        for (final item in assets) {
          if (item is! Map) continue;
          final name = item['name']?.toString().toLowerCase() ?? '';
          final url = item['browser_download_url']?.toString().trim() ?? '';
          if (url.isEmpty || !isHttps(url) || !name.endsWith('.apk')) continue;
          if (name.contains('arm64-v8a')) {
            downloadUrl = url;
            break;
          }
          if (name.contains('universal')) {
            universalUrl ??= url;
          }
          anyApkUrl ??= url;
        }
        if (downloadUrl == releaseUrl) {
          downloadUrl = universalUrl ?? anyApkUrl ?? releaseUrl;
        }
      }

      final notesRaw = decoded['body']?.toString().trim() ?? '';
      final publishedAt = DateTime.tryParse(
        decoded['published_at']?.toString() ?? '',
      );

      return UpdateCheckResult(
        update: AppUpdateInfo(
          tagName: tagName,
          releaseUrl: releaseUrl,
          downloadUrl: downloadUrl,
          notes: notesRaw,
          publishedAt: publishedAt,
        ),
      );
    } catch (_) {
      return const UpdateCheckResult(failed: true);
    } finally {
      client.close(force: true);
    }
  }

  /// Runs a silent auto-check at most once every 12 hours, skipping dismissed tags.
  static Future<AppUpdateInfo?> checkIfDue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastMs = prefs.getInt(_kLastCheckKey) ?? 0;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (lastMs > 0 && nowMs - lastMs < _kAutoCheckCooldown.inMilliseconds) {
        return null;
      }
      final result = await checkNow();
      final update = result.update;
      if (update == null) return null;
      final dismissed = prefs.getString(_kDismissedTagKey);
      if (dismissed == update.tagName) return null;
      return update;
    } catch (_) {
      return null;
    }
  }

  static Future<void> dismissVersion(String tagName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kDismissedTagKey, tagName);
    } catch (_) {
      // Non-fatal.
    }
  }
}

/// Shows a clean themed dialog notifying the user about a new GitHub Release.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateInfo info, {
  bool rememberDismiss = true,
}) async {
  final c = context.colors;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final lines = info.notes
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .take(6)
      .join('\n');

  await showDialog<void>(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      title: Row(
        children: [
          Icon(Icons.system_update_rounded, color: c.accent, size: 22),
          const SizedBox(width: 8),
          const Expanded(child: Text('Update Available')),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: c.accentSoft,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                'v$kAppVersion  →  ${info.tagName}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: c.accent,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              lines.isEmpty
                  ? 'A newer version of PipSlate is available on GitHub Releases.'
                  : lines,
              maxLines: 7,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: c.textSecondary,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (rememberDismiss) {
              UpdateCheckerService.dismissVersion(info.tagName);
            }
            Navigator.of(dialogCtx).pop();
          },
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: () async {
            Navigator.of(dialogCtx).pop();
            final uri = Uri.tryParse(info.downloadUrl);
            var opened = false;
            if (uri != null && uri.scheme == 'https') {
              try {
                opened = await launchUrl(
                  uri,
                  mode: LaunchMode.externalApplication,
                );
              } catch (_) {
                opened = false;
              }
            }
            if (!opened) {
              try {
                await Clipboard.setData(ClipboardData(text: info.downloadUrl));
                messenger?.showSnackBar(
                  SnackBar(
                    content: Text(
                      'Could not open browser — ${info.tagName} link copied',
                    ),
                  ),
                );
              } catch (_) {
                messenger?.showSnackBar(
                  const SnackBar(
                    content: Text('Could not open download link.'),
                  ),
                );
              }
            }
          },
          child: const Text('Download'),
        ),
      ],
    ),
  );
}
