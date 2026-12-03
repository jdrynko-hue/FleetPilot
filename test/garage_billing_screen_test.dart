import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fleetpilot/core/localization.dart';
import 'package:fleetpilot/garage/garage_billing_repository.dart';
import 'package:fleetpilot/garage/garage_billing_screen.dart';
import 'package:fleetpilot/garage/garage_billing_text.dart';

GarageEntitlement ent([Map<String, dynamic> extra = const {}]) =>
    GarageEntitlement.fromJson({'entitled': false, 'enforced': false, ...extra});

Future<List<String>> pump(WidgetTester tester, {
  String? country = 'GB', bool canManage = true, GarageEntitlement? state,
  Future<Uri> Function(String, String)? checkout,
  Future<Uri> Function()? portal, bool Function(Uri)? open,
  double width = 320, bool returned = false,
}) async {
  final calls = <String>[];
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: GarageBillingScreen(
    country: country, canManage: canManage, returnedFromCheckout: returned,
    load: () async => state ?? ent(),
    checkout: (plan, interval) async {
      calls.add('checkout:$plan:$interval');
      return checkout != null ? checkout(plan, interval)
          : Uri.parse('https://checkout.stripe.com/c/pay/x');
    },
    portal: () async {
      calls.add('portal');
      return portal != null ? portal() : Uri.parse('https://billing.stripe.com/p/session/x');
    },
    open: (uri) async { calls.add('open:${uri.host}'); return open?.call(uri) ?? true; },
  )));
  await tester.pumpAndSettle();
  return calls;
}

void main() {
  tearDown(() => AppLocale.language.value = 'en');

  test('every language has every subscription text, none empty, placeholders kept', () {
    for (final language in supportedLanguages) {
      expect(GarageBillingText.labels[language]?.length, GarageBillingText.keys.length, reason: language);
      for (final key in GarageBillingText.keys) {
        expect(GarageBillingText.get(key, language: language), isNotEmpty, reason: '$language $key');
      }
      for (final key in ['trialEnds', 'renews', 'endsOn']) {
        final text = GarageBillingText.format(key, {'date': '2027-01-02'}, language: language);
        expect(text, contains('2027-01-02'), reason: '$language $key');
        expect(text, isNot(contains('{date}')), reason: '$language $key');
      }
    }
  });

  test('Stripe URLs are accepted only from the exact Stripe hosts', () {
    expect(GarageBillingRepository.stripeUri('https://checkout.stripe.com/c/x', portal: false).host,
        'checkout.stripe.com');
    expect(GarageBillingRepository.stripeUri('https://billing.stripe.com/p/x', portal: true).host,
        'billing.stripe.com');
    for (final bad in <Object?>[null, 7, 'http://checkout.stripe.com/x',
        'https://checkout.stripe.com.evil.io/x', 'https://evil.io/checkout.stripe.com',
        'https://checkout.stripe.com:444/x', 'javascript:alert(1)']) {
      expect(() => GarageBillingRepository.stripeUri(bad, portal: false),
          throwsA(isA<GarageBillingException>()), reason: '$bad');
    }
    expect(() => GarageBillingRepository.stripeUri('https://billing.stripe.com/p/x', portal: false),
        throwsA(isA<GarageBillingException>()));
  });

  test('server errors map to safe failure kinds', () {
    expect(GarageBillingRepository.failureFor(403, {'error': 'Only the workshop owner'}), GarageBillingFailure.ownerOnly);
    expect(GarageBillingRepository.failureFor(409, {'error': 'This workshop already has a subscription. Use the billing portal.'}), GarageBillingFailure.exists);
    expect(GarageBillingRepository.failureFor(409, {'error': 'A checkout for another plan is still open.'}), GarageBillingFailure.pending);
    expect(GarageBillingRepository.failureFor(409, {'error': "Billing is not available in this workshop's currency"}), GarageBillingFailure.unavailable);
    expect(GarageBillingRepository.failureFor(404, {'error': 'This plan is not available yet'}), GarageBillingFailure.unavailable);
    expect(GarageBillingRepository.failureFor(500, 'boom'), GarageBillingFailure.generic);
  });

  test('prices: yearly is ten times monthly; unknown inputs are rejected', () {
    expect(garagePriceMinor('gbp', 'starter', 'month'), 3900);
    expect(garagePriceMinor('GBP', 'starter', 'year'), 39000);
    expect(garagePriceMinor('pln', 'pro', 'year'), 399000);
    expect(garagePriceMinor('usd', 'pro', 'month'), isNull);
    expect(garagePriceMinor('eur', 'gold', 'month'), isNull);
    expect(garagePriceMinor('eur', 'pro', 'week'), isNull);
    expect(garageMoney(3900, 'gbp'), '£39');
    expect(garageMoney(4500, 'eur'), '€45');
    expect(garageMoney(9900, 'pln'), '99 zł');
  });

  for (final locale in supportedLanguages) {
    testWidgets('plans, owner choice and single checkout at 320px in $locale', (tester) async {
      AppLocale.language.value = locale;
      final gate = Completer<Uri>();
      final calls = await pump(tester, checkout: (_, __) => gate.future);
      expect(find.text('${GarageBillingText.get('monthly', language: locale)}'), findsOneWidget);
      final trial = find.byKey(const Key('garage_billing_trial'));
      final team = find.byKey(const Key('garage_billing_choose_team'));
      final list = find.byType(Scrollable).first;
      final position = tester.state<ScrollableState>(list).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(trial, findsOneWidget);
      await tester.scrollUntilVisible(team, -160, scrollable: list);
      await tester.tap(team);
      await tester.pump();
      await tester.tap(team, warnIfMissed: false);
      await tester.pump();
      expect(calls, ['checkout:team:month']);
      gate.complete(Uri.parse('https://checkout.stripe.com/c/pay/x'));
      await tester.pumpAndSettle();
      expect(calls, ['checkout:team:month', 'open:checkout.stripe.com']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('prices follow the workshop country currency', (tester) async {
    for (final entry in {'GB': '£39 ', 'DE': '€45 ', 'PL': '99 zł '}.entries) {
      await pump(tester, country: entry.key);
      final text = tester.widget<Text>(find.byKey(const Key('garage_billing_price_starter'))).data!;
      expect(text, startsWith(entry.value), reason: entry.key);
    }
  });

  testWidgets('yearly toggle sends the year interval and shows ten months of price', (tester) async {
    final calls = await pump(tester);
    await tester.tap(find.textContaining(GarageBillingText.get('yearly')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('garage_billing_price_starter'))).data!, startsWith('£390 '));
    await tester.ensureVisible(find.byKey(const Key('garage_billing_choose_starter')));
    await tester.tap(find.byKey(const Key('garage_billing_choose_starter')));
    await tester.pumpAndSettle();
    expect(calls.first, 'checkout:starter:year');
  });

  testWidgets('unsupported country offers no checkout', (tester) async {
    final calls = await pump(tester, country: 'US');
    expect(find.byKey(const Key('garage_billing_unavailable')), findsOneWidget);
    expect(find.byKey(const Key('garage_billing_choose_starter')), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('non-owner sees status but no buttons', (tester) async {
    await pump(tester, canManage: false);
    expect(find.byKey(const Key('garage_billing_owner_only')), findsOneWidget);
    expect(find.byKey(const Key('garage_billing_choose_starter')), findsNothing);
    expect(find.byKey(const Key('garage_billing_manage')), findsNothing);
  });

  testWidgets('active subscription offers the portal, not a second checkout', (tester) async {
    final calls = await pump(tester, state: ent({
      'entitled': true, 'status': 'active', 'plan_code': 'starter', 'billing_interval': 'month',
      'currency': 'gbp', 'current_period_end': '2027-01-05T00:00:00Z'}));
    expect(find.byKey(const Key('garage_billing_choose_starter')), findsNothing);
    expect(find.textContaining('£39'), findsOneWidget);
    await tester.tap(find.byKey(const Key('garage_billing_manage')));
    await tester.pumpAndSettle();
    expect(calls, ['portal', 'open:billing.stripe.com']);
  });

  testWidgets('past_due shows the payment warning and portal', (tester) async {
    await pump(tester, state: ent({'status': 'past_due', 'payment_issue': true,
      'plan_code': 'team', 'billing_interval': 'month', 'currency': 'eur'}));
    expect(find.byKey(const Key('garage_billing_payment_issue')), findsOneWidget);
    expect(find.byKey(const Key('garage_billing_manage')), findsOneWidget);
  });

  testWidgets('canceled workshop may subscribe again and gets no trial promise', (tester) async {
    await pump(tester, state: ent({'status': 'canceled', 'plan_code': 'starter',
      'billing_interval': 'month', 'currency': 'gbp'}));
    expect(find.byKey(const Key('garage_billing_choose_starter')), findsOneWidget);
    expect(find.byKey(const Key('garage_billing_trial')), findsNothing);
  });

  testWidgets('server refusals show their own message and unlock the buttons', (tester) async {
    await pump(tester, checkout: (_, __) async =>
        throw const GarageBillingException(GarageBillingFailure.exists));
    await tester.ensureVisible(find.byKey(const Key('garage_billing_choose_pro')));
    await tester.tap(find.byKey(const Key('garage_billing_choose_pro')));
    await tester.pumpAndSettle();
    expect(find.text(GarageBillingText.get('exists')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('garage_billing_choose_pro'))).onPressed, isNotNull);
  });

  testWidgets('a browser that cannot open the page shows an error', (tester) async {
    await pump(tester, open: (_) => false);
    await tester.ensureVisible(find.byKey(const Key('garage_billing_choose_starter')));
    await tester.tap(find.byKey(const Key('garage_billing_choose_starter')));
    await tester.pumpAndSettle();
    expect(find.text(GarageBillingText.get('openFailed')), findsOneWidget);
  });

  testWidgets('load failure offers retry', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(MaterialApp(home: GarageBillingScreen(
      country: 'GB', canManage: true,
      load: () async { attempts++; if (attempts == 1) throw StateError('x'); return ent(); },
      checkout: (_, __) async => Uri.parse('https://checkout.stripe.com/x'),
      portal: () async => Uri.parse('https://billing.stripe.com/x'),
      open: (_) async => true)));
    await tester.pumpAndSettle();
    expect(find.text(GarageBillingText.get('loadError')), findsOneWidget);
    await tester.tap(find.byKey(const Key('garage_billing_retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('garage_billing_choose_starter')), findsOneWidget);
  });

  testWidgets('return from Checkout shows the confirmation with a refresh button', (tester) async {
    await pump(tester, returned: true);
    expect(find.byKey(const Key('garage_billing_returned')), findsOneWidget);
  });
}
