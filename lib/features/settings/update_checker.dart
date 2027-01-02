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
const int _kMaxResponseBytes = 1024 * 1024; // 1 MiB safety cap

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

/// Validates that [raw] is a well-formed `https://` URL on GitHub.
bool isValidGithubHttpsUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.host.isEmpty) {
    return false;
  }
  final host = uri.host.toLowerCase();
  return host == 'github.com' ||
      host.endsWith('.github.com') ||
      host == 'githubusercontent.com' ||
      host.endsWith('.githubusercontent.com');
}

/// Returns `true` when [latestTag] (e.g. `v1.1.0`) is a stable semver tag
/// strictly newer than [currentVersion] (e.g. `1.0.0`). Prerelease tags
/// containing `-` (e.g. `v1.1.0-beta.1`) are excluded.
bool isNewerAppVersion(String latestTag, String currentVersion) {
  final trimmed = latestTag.trim();
  if (trimmed.isEmpty || trimmed.contains('-')) return false;

  List<int> parseParts(String raw) {
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first
        .split('-')
        .first;
    final segments = cleaned.split('.');
    return [for (final seg in segments) int.tryParse(seg) ?? 0];
  }

  final latest = parseParts(trimmed);
  final current = parseParts(currentVersion);
  final len = latest.length > current.length ? latest.length : current.length;
  for (var i = 0; i < len; i++) {
    final l = i < latest.length ? latest[i] : 0;
    final c = i < current.length ? current[i] : 0;
    if (l != c) return l > c;
  }
  return false;
}

/// Picks the safest downloadable APK URL from GitHub Release [assets].
/// Prefers `universal` so 32-bit (`armeabi-v7a`) and `x86_64` devices do not
/// receive an uninstallable `arm64-v8a` APK, falling back to [releaseUrl].
String pickUpdateDownloadUrl(Object? assets, String releaseUrl) {
  if (assets is! List) return releaseUrl;
  String? universalUrl;
  String? arm64Url;
  String? anyApkUrl;
  for (final item in assets) {
    if (item is! Map) continue;
    final name = item['name']?.toString().toLowerCase() ?? '';
    final url = item['browser_download_url']?.toString().trim() ?? '';
    if (url.isEmpty || !isValidGithubHttpsUrl(url) || !name.endsWith('.apk')) {
      continue;
    }
    if (name.contains('universal')) {
      universalUrl ??= url;
    } else if (name.contains('arm64-v8a')) {
      arm64Url ??= url;
    }
    anyApkUrl ??= url;
  }
  return universalUrl ?? arm64Url ?? anyApkUrl ?? releaseUrl;
}

/// Converts markdown release notes into a concise plain-text preview.
String plainUpdateNotes(String raw, {int maxLines = 6}) {
  final cleaned = <String>[];
  for (final line in raw.split('\n')) {
    var t = line.trim();
    if (t.isEmpty || t == '---') continue;
    if (t.startsWith('|')) continue; // skip markdown tables
    if (t.startsWith('#')) {
      t = t.replaceFirst(RegExp(r'^#+\s*'), '').trim();
      if (t.toLowerCase() == 'changelog') continue;
    }
    t = t
        .replaceAll('**', '')
        .replaceAll('`', '')
        .replaceFirst(RegExp(r'^[-*]\s+'), '• ');
    if (t.isNotEmpty) cleaned.add(t);
    if (cleaned.length >= maxLines) break;
  }
  return cleaned.join('\n');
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
      final bytes = <int>[];
      await for (final chunk in response.timeout(_kRequestTimeout)) {
        if (bytes.length + chunk.length > _kMaxResponseBytes) {
          return const UpdateCheckResult(failed: true);
        }
        bytes.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        return const UpdateCheckResult(failed: true);
      }
      if (decoded['draft'] == true || decoded['prerelease'] == true) {
        return const UpdateCheckResult();
      }
      final tagName = decoded['tag_name']?.toString().trim() ?? '';
      final releaseUrl = decoded['html_url']?.toString().trim() ?? '';
      if (tagName.isEmpty || !isValidGithubHttpsUrl(releaseUrl)) {
        return const UpdateCheckResult(failed: true);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kLastCheckKey, DateTime.now().millisecondsSinceEpoch);

      if (!isNewerAppVersion(tagName, kAppVersion)) {
        return const UpdateCheckResult();
      }

      final downloadUrl = pickUpdateDownloadUrl(decoded['assets'], releaseUrl);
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
  final preview = plainUpdateNotes(info.notes);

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
              preview.isEmpty
                  ? 'A newer version of PipSlate is available on GitHub Releases.'
                  : preview,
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
          onPressed: () async {
            if (rememberDismiss) {
              await UpdateCheckerService.dismissVersion(info.tagName);
            }
            if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
          },
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: () async {
            Navigator.of(dialogCtx).pop();
            if (!isValidGithubHttpsUrl(info.downloadUrl)) {
              messenger?.clearSnackBars();
              messenger?.showSnackBar(
                const SnackBar(
                  content: Text('Invalid download URL.'),
                ),
              );
              return;
            }
            var opened = false;
            final uri = Uri.parse(info.downloadUrl);
            try {
              opened = await launchUrl(
                uri,
                mode: LaunchMode.externalApplication,
              );
            } catch (_) {
              opened = false;
            }
            if (!opened) {
              try {
                await Clipboard.setData(ClipboardData(text: info.downloadUrl));
                messenger?.clearSnackBars();
                messenger?.showSnackBar(
                  SnackBar(
                    content: Text(
                      'Could not open browser — ${info.tagName} link copied',
                    ),
                  ),
                );
              } catch (_) {
                messenger?.clearSnackBars();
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
