class AppConfig {
  // Enable with the Fleet owner MFA migration and an exercised recovery path.
  static const fleetOwnerMfaEnabled =
      bool.fromEnvironment('FLOTARYX_FLEET_OWNER_MFA');

  // Enable after the audit feed migration is installed on the target backend.
  static const fleetAuditEnabled = bool.fromEnvironment('FLOTARYX_FLEET_AUDIT');

  static const qaAuthCallback = String.fromEnvironment('QA_AUTH_CALLBACK_URL');
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  // Explicit QA build opt-in; a production backend can never enable this.
  static const _ecosystemRequested = bool.fromEnvironment('FLOTARYX_ECOSYSTEM_QA');
  static bool isEcosystemQaBackend(String url) =>
      url == 'https://fyestmquqvkdebxxbcky.supabase.co';
  static bool get ecosystemQaEnabled =>
      _ecosystemRequested && isEcosystemQaBackend(supabaseUrl);

  // Depends on the reviewed recovery SQL proposal. No production opt-in yet.
  static const _bookingRecoveryRequested =
      bool.fromEnvironment('FLOTARYX_BOOKING_RECOVERY_QA');
  static bool bookingRecoveryEnabledFor(String url, {bool qa = false,
      bool recovery = false}) => qa && recovery && isEcosystemQaBackend(url);
  static bool get bookingRecoveryQaEnabled => bookingRecoveryEnabledFor(supabaseUrl,
      qa: _ecosystemRequested, recovery: _bookingRecoveryRequested);

  static const _bookingDirectoryQaRequested =
      bool.fromEnvironment('FLOTARYX_BOOKING_DIRECTORY_QA');
  static const _bookingDirectoryProductionRequested =
      bool.fromEnvironment('FLOTARYX_BOOKING_DIRECTORY_PRODUCTION');
  static bool bookingDirectoryEnabledFor(String url, {bool qa = false,
      bool directory = false, bool production = false,
      bool productionDirectory = false}) =>
      ecosystemEnabledFor(url, qa: qa && directory,
          production: production && productionDirectory);
  static bool get bookingDirectoryEnabled => bookingDirectoryEnabledFor(supabaseUrl,
      qa: _ecosystemRequested, directory: _bookingDirectoryQaRequested,
      production: _productionRequested,
      productionDirectory: _bookingDirectoryProductionRequested);

  // Production is a separate explicit build opt-in after backend installation.
  // Neither flag can connect the ecosystem to an arbitrary backend.
  static const _productionRequested =
      bool.fromEnvironment('FLOTARYX_ECOSYSTEM_PRODUCTION');
  static bool ecosystemEnabledFor(String url, {bool qa = false, bool production = false}) =>
      (qa && isEcosystemQaBackend(url)) ||
      (production && url == 'https://wqhymmtiawfwjikdaujo.supabase.co');
  static bool get ecosystemEnabled => ecosystemEnabledFor(supabaseUrl,
      qa: _ecosystemRequested, production: _productionRequested);

  // Garage subscription page. Separate opt-in per backend, off by default, and
  // only reachable when the Garage ecosystem itself is enabled for that backend.
  static const _garageBillingQaRequested =
      bool.fromEnvironment('FLOTARYX_GARAGE_BILLING');
  static const _garageBillingProductionRequested =
      bool.fromEnvironment('FLOTARYX_GARAGE_BILLING_PRODUCTION');
  static bool garageBillingEnabledFor(String url, {bool qa = false,
      bool production = false, bool qaBilling = false,
      bool productionBilling = false}) =>
      ecosystemEnabledFor(url, qa: qa && qaBilling,
          production: production && productionBilling);
  static bool get garageBillingEnabled => garageBillingEnabledFor(supabaseUrl,
      qa: _ecosystemRequested, production: _productionRequested,
      qaBilling: _garageBillingQaRequested,
      productionBilling: _garageBillingProductionRequested);

  static bool get isConfigured =>
      supabaseUrl.trim().isNotEmpty && supabasePublishableKey.trim().isNotEmpty;
}
