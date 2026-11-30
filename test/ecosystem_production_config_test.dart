import 'package:flutter_test/flutter_test.dart';
import 'package:fleetpilot/core/app_config.dart';

void main() {
  const qa = 'https://fyestmquqvkdebxxbcky.supabase.co';
  const production = 'https://wqhymmtiawfwjikdaujo.supabase.co';
  test('QA booking recovery requires both QA flags and the QA backend', () {
    expect(AppConfig.bookingRecoveryEnabledFor(qa, qa: true, recovery: true), isTrue);
    expect(AppConfig.bookingRecoveryEnabledFor(qa, qa: true), isFalse);
    expect(AppConfig.bookingRecoveryEnabledFor(qa, recovery: true), isFalse);
    for (final url in [production, '$qa/', '$qa.evil.test', 'https://example.test']) {
      expect(AppConfig.bookingRecoveryEnabledFor(url, qa: true, recovery: true), isFalse);
    }
  });
  test('production booking recovery requires both production flags and the exact backend', () {
    expect(AppConfig.bookingRecoveryEnabledFor(production), isFalse);
    expect(AppConfig.bookingRecoveryEnabledFor(production, production: true), isFalse);
    expect(AppConfig.bookingRecoveryEnabledFor(production, productionRecovery: true), isFalse);
    expect(AppConfig.bookingRecoveryEnabledFor(production, production: true,
      productionRecovery: true), isTrue);
    for (final url in [qa, '$production/', '$production.evil.test', 'https://example.test']) {
      expect(AppConfig.bookingRecoveryEnabledFor(url, production: true,
        productionRecovery: true), isFalse);
    }
    expect(AppConfig.bookingRecoveryEnabledFor(production, production: true,
      recovery: true), isFalse);
  });
  test('each deployment requires its own explicit opt-in', () {
    expect(AppConfig.ecosystemEnabledFor(qa), isFalse);
    expect(AppConfig.ecosystemEnabledFor(production), isFalse);
    expect(AppConfig.ecosystemEnabledFor(qa, qa: true), isTrue);
    expect(AppConfig.ecosystemEnabledFor(production, production: true), isTrue);
    expect(AppConfig.ecosystemEnabledFor(qa, production: true), isFalse);
    expect(AppConfig.ecosystemEnabledFor(production, qa: true), isFalse);
  });
  test('flags cannot enable untrusted, insecure or lookalike backends', () {
    for (final url in ['http://wqhymmtiawfwjikdaujo.supabase.co',
      '$production.evil.test', '$production/', '$qa.evil.test',
      'https://example.test', '']) {
      expect(AppConfig.ecosystemEnabledFor(url, qa: true, production: true), isFalse);
    }
  });
}
