import 'dart:convert';

import 'package:flutter/services.dart';

/// Reference metadata. Payment and authorization decisions remain server-side.
final class MarketProfile {
  MarketProfile._(Map<String, Object?> data)
    : country = data['country'] as String,
      language = data['language'] as String,
      primaryForLanguage = data['primary_for_language'] as bool,
      locale = data['locale'] as String,
      currency = data['currency'] as String,
      checkoutCurrency = data['checkout_currency'] as String?,
      standardVatBasisPoints = data['vat_standard_bps'] as int,
      status = data['status'] as String,
      trialDays = data['trial_days'] as int,
      direction = data['direction'] as String,
      timeZone = data['timezone'] as String,
      distanceUnit = data['distance_unit'] as String,
      fuelUnit = data['fuel_unit'] as String,
      datePattern = data['display_date_pattern'] as String,
      phonePrefix = data['phone_prefix'] as String,
      addressOrder = List<String>.unmodifiable(data['address_order'] as List),
      legalDocuments = List<String>.unmodifiable(data['legal_documents'] as List),
      features = Map<String, bool>.unmodifiable(
        data['features'] as Map<String, Object?>,
      ),
      releaseGates = Map<String, bool>.unmodifiable(
        data['release_gates'] as Map<String, Object?>,
      );

  final String country;
  final String language;
  final bool primaryForLanguage;
  final String locale;
  final String currency;
  final String? checkoutCurrency;
  final int standardVatBasisPoints;
  final String status;
  final int trialDays;
  final String direction;
  final String timeZone;
  final String distanceUnit;
  final String fuelUnit;
  final String datePattern;
  final String phonePrefix;
  final List<String> addressOrder;
  final List<String> legalDocuments;
  final Map<String, bool> features;
  final Map<String, bool> releaseGates;
}

final class MarketRegistry {
  MarketRegistry._(Map<String, MarketProfile> markets)
    : _markets = Map.unmodifiable(markets);

  factory MarketRegistry.fromJson(String source) {
    final data = jsonDecode(source) as Map<String, Object?>;
    if (data['schema_version'] != 1) {
      throw const FormatException('Unsupported market registry schema');
    }
    final defaults = data['defaults'] as Map<String, Object?>;
    final markets = <String, MarketProfile>{};
    for (final entry in data['markets'] as List) {
      final market = MarketProfile._({
        ...defaults,
        ...entry as Map<String, Object?>,
      });
      if (markets.containsKey(market.country)) {
        throw FormatException('Duplicate market: ${market.country}');
      }
      markets[market.country] = market;
    }
    return MarketRegistry._(markets);
  }

  static Future<MarketRegistry> load() async =>
      MarketRegistry.fromJson(await rootBundle.loadString('assets/markets.json'));

  final Map<String, MarketProfile> _markets;

  Iterable<MarketProfile> get markets => _markets.values;

  MarketProfile? forCountry(String country) =>
      _markets[country.trim().toUpperCase()];

  MarketProfile? defaultForLanguage(String language) =>
      _markets.values.where((market) =>
          market.language == language.toLowerCase().trim() &&
          market.primaryForLanguage).firstOrNull;
}
