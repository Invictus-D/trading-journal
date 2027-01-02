import 'package:flutter_test/flutter_test.dart';
import 'package:trading_journal/features/settings/update_checker.dart';

void main() {
  group('isNewerAppVersion', () {
    test('compares semver tags accurately', () {
      expect(isNewerAppVersion('v1.0.1', '1.0.0'), isTrue);
      expect(isNewerAppVersion('v1.1.0', '1.0.9'), isTrue);
      expect(isNewerAppVersion('v2.0', '1.9.9'), isTrue);
      expect(isNewerAppVersion('v1.0.0', '1.0.0'), isFalse);
      expect(isNewerAppVersion('v0.9.9', '1.0.0'), isFalse);
      expect(isNewerAppVersion('v1.0.0+5', '1.0.0'), isFalse);
    });

    test('ignores prerelease and empty tags', () {
      expect(isNewerAppVersion('v1.1.0-beta.1', '1.0.0'), isFalse);
      expect(isNewerAppVersion('v2.0.0-rc.1', '1.0.0'), isFalse);
      expect(isNewerAppVersion('', '1.0.0'), isFalse);
    });
  });

  group('isValidGithubHttpsUrl', () {
    test('accepts valid GitHub https URLs only', () {
      expect(
        isValidGithubHttpsUrl('https://github.com/Invictus-D/PipSlate/releases'),
        isTrue,
      );
      expect(
        isValidGithubHttpsUrl(
          'https://objects.githubusercontent.com/pipslate.apk',
        ),
        isTrue,
      );
      expect(isValidGithubHttpsUrl('http://github.com/Invictus-D'), isFalse);
      expect(isValidGithubHttpsUrl('https:///no-host'), isFalse);
      expect(isValidGithubHttpsUrl('https://evil.example.com/a.apk'), isFalse);
      expect(isValidGithubHttpsUrl('https://fakegithub.com/a.apk'), isFalse);
    });
  });

  group('pickUpdateDownloadUrl', () {
    test('prefers universal APK over split ABIs and falls back safely', () {
      const releaseUrl = 'https://github.com/Invictus-D/PipSlate/releases/v1.1.0';
      const assets = [
        {
          'name': 'PipSlate-v1.1.0-arm64-v8a.apk',
          'browser_download_url':
              'https://github.com/Invictus-D/PipSlate/releases/download/v1.1.0/arm64.apk',
        },
        {
          'name': 'PipSlate-v1.1.0-universal.apk',
          'browser_download_url':
              'https://github.com/Invictus-D/PipSlate/releases/download/v1.1.0/universal.apk',
        },
        {
          'name': 'PipSlate-v1.1.0-armeabi-v7a.apk',
          'browser_download_url':
              'https://github.com/Invictus-D/PipSlate/releases/download/v1.1.0/v7a.apk',
        },
      ];
      expect(
        pickUpdateDownloadUrl(assets, releaseUrl),
        'https://github.com/Invictus-D/PipSlate/releases/download/v1.1.0/universal.apk',
      );
      expect(pickUpdateDownloadUrl(const [], releaseUrl), releaseUrl);
    });
  });

  group('plainUpdateNotes', () {
    test('strips markdown noise and tables cleanly', () {
      const raw = '''
# Changelog
## v1.1.0
| File | Size |
| :--- | :--- |
- **Smart Picker**: added `popularSymbols`
''';
      expect(
        plainUpdateNotes(raw),
        'v1.1.0\n• Smart Picker: added popularSymbols',
      );
    });
  });
}
