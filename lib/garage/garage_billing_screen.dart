import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/billing_markets.dart';
import '../core/localization.dart';
import 'garage_billing_repository.dart';
import 'garage_billing_text.dart';
import 'garage_ui_text.dart';

/// Owner-facing subscription page for one workshop location.
/// It only starts Stripe Checkout / the customer portal; whether a workshop is
/// entitled is decided by the server (enforcement is a separate, later switch).
class GarageBillingScreen extends StatefulWidget {
  const GarageBillingScreen({
    required this.country,
    required this.canManage,
    required this.load,
    required this.checkout,
    required this.portal,
    required this.open,
    this.returnedFromCheckout = false,
    super.key,
  });

  factory GarageBillingScreen.forRepository({
    required GarageBillingRepository repository,
    required String workspaceId,
    required String? country,
    required bool canManage,
    bool returnedFromCheckout = false,
  }) => GarageBillingScreen(
    country: country,
    canManage: canManage,
    returnedFromCheckout: returnedFromCheckout,
    load: () => repository.entitlement(workspaceId),
    checkout: (plan, interval) => repository.checkoutUrl(
      workspaceId: workspaceId, plan: plan, interval: interval),
    portal: () => repository.portalUrl(workspaceId),
    open: (uri) => launchUrl(uri,
      mode: LaunchMode.platformDefault, webOnlyWindowName: '_self'),
  );

  final String? country;
  final bool canManage, returnedFromCheckout;
  final Future<GarageEntitlement> Function() load;
  final Future<Uri> Function(String plan, String interval) checkout;
  final Future<Uri> Function() portal;
  final Future<bool> Function(Uri uri) open;

  @override
  State<GarageBillingScreen> createState() => _GarageBillingScreenState();
}

class _GarageBillingScreenState extends State<GarageBillingScreen> {
  late Future<GarageEntitlement> _future = widget.load();
  String _interval = 'month';
  bool _busy = false;
  String? _errorKey;

  static const _known = {'trialing', 'active', 'past_due', 'canceled', 'unpaid', 'paused'};

  String? get _currency {
    final code = widget.country == null ? null : currencyForFleetCountry(widget.country!);
    return code?.toLowerCase();
  }

  String _t(String key) => GarageBillingText.get(key);

  String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  String _errorFor(Object error) => switch (error is GarageBillingException ? error.failure : GarageBillingFailure.generic) {
    GarageBillingFailure.ownerOnly => 'ownerOnly',
    GarageBillingFailure.exists => 'exists',
    GarageBillingFailure.pending => 'pending',
    GarageBillingFailure.unavailable => 'unavailable',
    GarageBillingFailure.generic => 'openFailed',
  };

  Future<void> _run(Future<Uri> Function() action) async {
    if (_busy) return;
    setState(() { _busy = true; _errorKey = null; });
    try {
      final uri = await action();
      if (!await widget.open(uri)) throw const GarageBillingException(GarageBillingFailure.generic);
    } catch (error) {
      if (mounted) setState(() => _errorKey = _errorFor(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reload() => setState(() { _future = widget.load(); _errorKey = null; });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_t('title'))),
    body: FutureBuilder<GarageEntitlement>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || snapshot.data == null) {
          return Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
            mainAxisSize: MainAxisSize.min, children: [
              Text(_t('loadError'), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(key: const Key('garage_billing_retry'), onPressed: _reload,
                child: Text(GarageUiText.get('retry'))),
            ])));
        }
        return _content(context, snapshot.data!);
      },
    ),
  );

  Widget _content(BuildContext context, GarageEntitlement e) {
    final theme = Theme.of(context);
    final currency = _currency;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(_t('intro'), key: const Key('garage_billing_intro')),
      const SizedBox(height: 16),
      if (widget.returnedFromCheckout) Card(child: Padding(padding: const EdgeInsets.all(12),
        child: Row(children: [
          const Icon(Icons.check_circle_outline), const SizedBox(width: 12),
          Expanded(child: Text(_t('returned'), key: const Key('garage_billing_returned'))),
          IconButton(key: const Key('garage_billing_reload'), tooltip: GarageUiText.get('refresh'),
            onPressed: _reload, icon: const Icon(Icons.refresh)),
        ]))),
      _statusCard(theme, e),
      if (!widget.canManage) Padding(padding: const EdgeInsets.only(top: 12),
        child: Text(_t('ownerOnly'), key: const Key('garage_billing_owner_only')))
      else if (e.canStartCheckout) ..._plans(theme, e, currency)
      else Padding(padding: const EdgeInsets.only(top: 12), child: FilledButton.icon(
        key: const Key('garage_billing_manage'),
        onPressed: _busy ? null : () => _run(widget.portal),
        icon: const Icon(Icons.manage_accounts_outlined), label: Text(_t('manage')))),
      if (_errorKey != null) Padding(padding: const EdgeInsets.only(top: 12),
        child: Text(_t(_errorKey!), key: const Key('garage_billing_error'),
          style: TextStyle(color: theme.colorScheme.error))),
      const SizedBox(height: 16),
      Text(_t('stripe'), style: theme.textTheme.bodySmall),
    ]);
  }

  Widget _statusCard(ThemeData theme, GarageEntitlement e) {
    final status = e.status;
    final lines = <String>[];
    if (status == 'trialing' && e.trialEnd != null) {
      lines.add(GarageBillingText.format('trialEnds', {'date': _date(e.trialEnd!)}));
    } else if (e.cancelAtPeriodEnd && e.currentPeriodEnd != null &&
        (status == 'active' || status == 'trialing')) {
      lines.add(GarageBillingText.format('endsOn', {'date': _date(e.currentPeriodEnd!)}));
    } else if (status == 'active' && e.currentPeriodEnd != null) {
      lines.add(GarageBillingText.format('renews', {'date': _date(e.currentPeriodEnd!)}));
    }
    final plan = e.planCode == null ? null : e.planCode![0].toUpperCase() + e.planCode!.substring(1);
    final price = (e.currency != null && e.planCode != null && e.billingInterval != null)
        ? garagePriceMinor(e.currency!, e.planCode!, e.billingInterval!) : null;
    return Card(key: const Key('garage_billing_status'), child: Padding(
      padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(status != null && _known.contains(status) ? tr(status) : _t('none'),
            key: const Key('garage_billing_status_text'), style: theme.textTheme.titleMedium),
          if (plan != null) Text(price == null ? plan : '$plan · ${garageMoney(price, e.currency!)} '
            '${_t(e.billingInterval == 'year' ? 'perYear' : 'perMonth')} (${_t('exclVat')})'),
          for (final line in lines) Text(line),
          if (e.paymentIssue) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text(_t('paymentIssue'), key: const Key('garage_billing_payment_issue'),
              style: TextStyle(color: theme.colorScheme.error))),
        ])));
  }

  List<Widget> _plans(ThemeData theme, GarageEntitlement e, String? currency) {
    if (currency == null || !garageMonthlyMinor.containsKey(currency)) {
      return [Padding(padding: const EdgeInsets.only(top: 12),
        child: Text(_t('unavailable'), key: const Key('garage_billing_unavailable')))];
    }
    return [
      const SizedBox(height: 16),
      SegmentedButton<String>(
        key: const Key('garage_billing_interval'),
        segments: [
          ButtonSegment(value: 'month', label: Text(_t('monthly'))),
          ButtonSegment(value: 'year', label: Text('${_t('yearly')} · ${_t('yearlyBadge')}')),
        ],
        selected: {_interval},
        onSelectionChanged: _busy ? null : (s) => setState(() => _interval = s.first),
      ),
      const SizedBox(height: 12),
      for (final plan in garagePlans) Card(child: Padding(
        padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(plan[0].toUpperCase() + plan.substring(1), style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('${garageMoney(garagePriceMinor(currency, plan, _interval)!, currency)} '
              '${_t(_interval == 'year' ? 'perYear' : 'perMonth')} · ${_t('exclVat')}',
              key: Key('garage_billing_price_$plan')),
            const SizedBox(height: 12),
            FilledButton(key: Key('garage_billing_choose_$plan'),
              onPressed: _busy ? null : () => _run(() => widget.checkout(plan, _interval)),
              child: Text(_t('choose'))),
          ]))),
      if (e.status == null) Text(_t('trial'), key: const Key('garage_billing_trial'),
        style: theme.textTheme.bodySmall),
    ];
  }
}
