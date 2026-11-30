import 'package:fleetpilot/garage/garage_ui_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Garage translations preserve each key and its interpolation slots', () {
    const keys = GarageUiText.keys;
    const labels = GarageUiText.labels;
    final placeholder = RegExp(r'\{[a-zA-Z_][a-zA-Z0-9_]*\}');
    Set<String> slots(String text) =>
        placeholder.allMatches(text).map((match) => match.group(0)!).toSet();

    expect(keys.toSet(), hasLength(keys.length));
    expect(
      labels.keys,
      unorderedEquals([
        'en',
        'pl',
        'de',
        'sk',
        'cs',
        'hu',
        'ro',
        'es',
        'fr',
        'it',
        'uk',
        'pt',
      ]),
    );
    for (final entry in labels.entries) {
      expect(entry.value, hasLength(keys.length), reason: entry.key);
      for (var index = 0; index < keys.length; index++) {
        final key = keys[index];
        final context = '${entry.key}/$key at position $index';
        final translated = entry.value[index];
        expect(translated.trim(), isNotEmpty, reason: context);
        expect(
          GarageUiText.get(key, language: entry.key),
          translated,
          reason: context,
        );
        expect(slots(translated), slots(labels['en']![index]), reason: context);
      }
    }
  });
}
