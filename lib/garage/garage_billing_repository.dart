import 'package:supabase_flutter/supabase_flutter.dart';

/// Approved Garage prices, minor units, excl. VAT, per workshop location.
/// Display only: the server re-checks every amount against its own catalogue
/// (tests/garage_billing_price_parity_test.dart keeps both lists identical).
const garagePlans = <String>['starter', 'team', 'pro'];
const garageMonthlyMinor = <String, Map<String, int>>{
  'gbp': {'starter': 3900, 'team': 7900, 'pro': 13900},
  'eur': {'starter': 4500, 'team': 8900, 'pro': 15900},
  'pln': {'starter': 9900, 'team': 21900, 'pro': 39900},
};

/// Yearly is ten times monthly (two months free).
int? garagePriceMinor(String currency, String plan, String interval) {
  final monthly = garageMonthlyMinor[currency.toLowerCase()]?[plan];
  if (monthly == null) return null;
  return switch (interval) { 'month' => monthly, 'year' => monthly * 10, _ => null };
}

String garageMoney(int minor, String currency) {
  final value = (minor / 100).toStringAsFixed(minor % 100 == 0 ? 0 : 2);
  return switch (currency.toLowerCase()) {
    'gbp' => '£$value',
    'eur' => '€$value',
    _ => '$value zł',
  };
}

enum GarageBillingFailure { ownerOnly, exists, pending, unavailable, generic }

class GarageBillingException implements Exception {
  const GarageBillingException(this.failure);
  final GarageBillingFailure failure;
  @override
  String toString() => 'GarageBillingException($failure)';
}

class GarageEntitlement {
  const GarageEntitlement({
    required this.entitled,
    required this.enforced,
    this.status,
    this.planCode,
    this.billingInterval,
    this.currency,
    this.trialEnd,
    this.currentPeriodEnd,
    this.cancelAtPeriodEnd = false,
    this.paymentIssue = false,
  });

  factory GarageEntitlement.fromJson(Map<String, dynamic> json) {
    DateTime? date(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
    String? text(Object? v) => v is String && v.isNotEmpty ? v : null;
    return GarageEntitlement(
      entitled: json['entitled'] == true,
      enforced: json['enforced'] == true,
      status: text(json['status']),
      planCode: text(json['plan_code']),
      billingInterval: text(json['billing_interval']),
      currency: text(json['currency']),
      trialEnd: date(json['trial_end']),
      currentPeriodEnd: date(json['current_period_end']),
      cancelAtPeriodEnd: json['cancel_at_period_end'] == true,
      paymentIssue: json['payment_issue'] == true,
    );
  }

  final bool entitled;
  final bool enforced;
  final String? status, planCode, billingInterval, currency;
  final DateTime? trialEnd, currentPeriodEnd;
  final bool cancelAtPeriodEnd, paymentIssue;

  /// A finished or never-started subscription may start a new Checkout; every
  /// other state is managed in the Stripe customer portal.
  bool get canStartCheckout =>
      status == null || status == 'canceled' || status == 'incomplete_expired';
}

/// Thin client for the owner-only `flotaryx-garage-billing` Edge function.
/// The function checks the session, ownership, price and currency itself.
class GarageBillingRepository {
  const GarageBillingRepository(this.client);
  final SupabaseClient client;

  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$',
  );

  static Uri stripeUri(Object? value, {required bool portal}) {
    final uri = value is String ? Uri.tryParse(value) : null;
    final host = portal ? 'billing.stripe.com' : 'checkout.stripe.com';
    if (uri == null || uri.scheme != 'https' || uri.host != host || uri.hasPort) {
      throw const GarageBillingException(GarageBillingFailure.generic);
    }
    return uri;
  }

  static GarageBillingFailure failureFor(int status, Object? details) {
    final text = (details is Map ? details['error'] : details)?.toString().toLowerCase() ?? '';
    if (status == 403) return GarageBillingFailure.ownerOnly;
    if (status == 409) {
      if (text.contains('already has a subscription')) return GarageBillingFailure.exists;
      if (text.contains('still open')) return GarageBillingFailure.pending;
      if (text.contains('currency')) return GarageBillingFailure.unavailable;
    }
    if (status == 404 && text.contains('not available')) return GarageBillingFailure.unavailable;
    return GarageBillingFailure.generic;
  }

  Future<GarageEntitlement> entitlement(String workspaceId) async {
    if (!_uuid.hasMatch(workspaceId)) throw ArgumentError('Invalid workshop');
    final result = await client
        .rpc('garage_workspace_entitlement', params: {'p_workspace': workspaceId})
        .timeout(const Duration(seconds: 15));
    if (result is! Map) throw const FormatException('Entitlement not confirmed');
    return GarageEntitlement.fromJson(Map<String, dynamic>.from(result));
  }

  Future<Uri> checkoutUrl({
    required String workspaceId,
    required String plan,
    required String interval,
  }) async {
    if (!garagePlans.contains(plan) || !const ['month', 'year'].contains(interval)) {
      throw ArgumentError('Invalid plan');
    }
    final data = await _call({
      'action': 'checkout',
      'workspace_id': workspaceId,
      'plan_code': plan,
      'billing_interval': interval,
    });
    return stripeUri(data['url'], portal: false);
  }

  Future<Uri> portalUrl(String workspaceId) async {
    final data = await _call({'action': 'portal', 'workspace_id': workspaceId});
    return stripeUri(data['url'], portal: true);
  }

  Future<Map<String, dynamic>> _call(Map<String, dynamic> body) async {
    if (!_uuid.hasMatch(body['workspace_id'] as String? ?? '')) {
      throw ArgumentError('Invalid workshop');
    }
    if (client.auth.currentSession == null) throw StateError('Sign in required');
    try {
      final response = await client.functions
          .invoke('flotaryx-garage-billing', body: body)
          .timeout(const Duration(seconds: 30));
      final data = response.data;
      if (data is! Map) throw const GarageBillingException(GarageBillingFailure.generic);
      return Map<String, dynamic>.from(data);
    } on FunctionException catch (e) {
      throw GarageBillingException(failureFor(e.status, e.details));
    }
  }
}
