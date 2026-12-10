import 'package:flutter_test/flutter_test.dart';
import 'package:fleetpilot/core/locale_preferences.dart';
import 'package:fleetpilot/core/localization.dart';

const _statusKeys = <String>['trialing', 'past_due', 'canceled', 'unpaid', 'paused'];

void main() {
  tearDown(() => initializeAppLanguage(uri: Uri.parse('https://example.test/app/'), device: 'en'));

  for (final language in supportedLanguages) {
    test('subscription statuses are translated in $language', () {
      selectAppLanguage(language);
      selectAppLanguage('en');
      final english = {for (final key in _statusKeys) key: tr(key)};
      selectAppLanguage(language);
      for (final key in _statusKeys) {
        final value = tr(key);
        expect(value, isNot(key), reason: '$language is missing "$key"');
        if (language != 'en') {
          expect(value, isNot(english[key]), reason: '$language falls back to English for "$key"');
        }
      }
    });
  }
}
