import 'package:fleetpilot/core/localization.dart';
import 'package:fleetpilot/core/market_registry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every selector language has a staging market with closed release gates', () async {
    final registry = await MarketRegistry.load();
    expect(registry.markets.length, 12);
    for (final language in supportedLanguages) {
      final market = registry.defaultForLanguage(language)!;
      expect(market.language, language);
      expect(market.status, 'staging');
      expect(market.trialDays, 7);
      expect(market.legalDocuments.length, 6);
      expect(market.releaseGates.values, everyElement(isFalse));
    }
    expect(registry.forCountry(' gb ')?.distanceUnit, 'mi');
    expect(registry.defaultForLanguage('en')?.country, 'GB');
    expect(registry.defaultForLanguage('uk')?.country, 'UA');
    expect(registry.forCountry('PL')?.checkoutCurrency, 'PLN');
    expect(registry.forCountry('SK')?.checkoutCurrency, 'EUR');
    expect(registry.forCountry('DE')?.standardVatBasisPoints, 1900);
    for (final country in ['CZ', 'HU', 'RO', 'UA']) {
      expect(registry.forCountry(country)?.checkoutCurrency, isNull);
    }
  });
}
