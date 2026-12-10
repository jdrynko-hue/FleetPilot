import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/localization.dart';
import '../data/models.dart';
import 'fleet_owner_mfa_text.dart';

class FleetOwnerMfaScreen extends StatefulWidget {
  const FleetOwnerMfaScreen({
    required this.auth,
    required this.onVerified,
    required this.otherFleets,
    required this.onFleetSelected,
    this.enrollBackup = false,
    super.key,
  });

  final GoTrueClient auth;
  final VoidCallback onVerified;
  final List<CompanyMembership> otherFleets;
  final ValueChanged<String> onFleetSelected;
  final bool enrollBackup;

  @override
  State<FleetOwnerMfaScreen> createState() => _FleetOwnerMfaScreenState();
}

class _FleetOwnerMfaScreenState extends State<FleetOwnerMfaScreen> {
  final _code = TextEditingController();
  late final String? _accountId = widget.auth.currentUser?.id;
  List<Factor>? _factors;
  String? _factorId;
  String? _challengeId;
  String? _secret;
  bool _busy = false;
  bool _failed = false;
  bool _backupConfigured = false;

  static const _primaryName = 'Flotaryx Fleet';
  static const _backupName = 'Flotaryx Fleet backup';

  bool get _current =>
      mounted && _accountId != null && widget.auth.currentUser?.id == _accountId;

  @override
  void initState() {
    super.initState();
    _run(_loadFactors);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await action();
    } catch (_) {
      if (_current) setState(() => _failed = true);
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _loadFactors() async {
    final result = await widget.auth.mfa.listFactors();
    if (!_current) return;
    final factors = widget.enrollBackup
        ? <Factor>[]
        : [...result.totp, ...result.phone];
    setState(() {
      _factors = factors;
      _backupConfigured = widget.enrollBackup &&
          result.totp.any((factor) => factor.friendlyName == _backupName);
      _factorId = factors.isEmpty ? null : factors.first.id;
    });
  }

  Future<void> _enroll() async {
    final mfa = widget.auth.mfa;
    if (widget.enrollBackup &&
        mfa.getAuthenticatorAssuranceLevel().currentLevel !=
            AuthenticatorAssuranceLevels.aal2) {
      throw StateError('Verify the current factor before adding a backup');
    }
    final name = widget.enrollBackup ? _backupName : _primaryName;
    final factors = await widget.auth.mfa.listFactors();
    for (final factor in factors.all) {
      if (!_current) return;
      if (factor.status == FactorStatus.unverified &&
          factor.friendlyName == name) {
        await widget.auth.mfa.unenroll(factor.id);
      }
    }
    if (!_current) return;
    final result = await widget.auth.mfa.enroll(
      factorType: FactorType.totp,
      issuer: 'Flotaryx',
      friendlyName: name,
    );
    if (!_current) return;
    final secret = result.totp?.secret;
    if (secret == null || secret.isEmpty) throw StateError('TOTP unavailable');
    setState(() {
      _factorId = result.id;
      _secret = secret;
    });
  }

  bool get _usesPhone => _factors?.any(
    (factor) => factor.id == _factorId && factor.factorType == FactorType.phone,
  ) ?? false;

  Future<void> _sendPhoneCode() async {
    final result = await widget.auth.mfa.challenge(factorId: _factorId!);
    if (_current) setState(() => _challengeId = result.id);
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _failed = true);
      return;
    }
    final mfa = widget.auth.mfa;
    final factorId = _factorId!;
    if (_usesPhone) {
      await mfa.verify(factorId: factorId, challengeId: _challengeId!, code: code);
    } else {
      await mfa.challengeAndVerify(factorId: factorId, code: code);
    }
    if (!_current) return;
    if (mfa.getAuthenticatorAssuranceLevel().currentLevel !=
        AuthenticatorAssuranceLevels.aal2) {
      throw StateError('Second factor was not verified');
    }
    _code.clear();
    setState(() => _secret = null);
    widget.onVerified();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final factors = _factors;
    final readyForCode = _factorId != null && (!_usesPhone || _challengeId != null);
    return Scaffold(
      appBar: AppBar(
        title: Text(fleetMfaText(
          widget.enrollBackup ? 'fleet_mfa_backup' : 'fleet_mfa_title',
        )),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (factors == null && !_busy)
                  FilledButton(
                    onPressed: () => _run(_loadFactors),
                    child: Text(tr('try_again')),
                  ),
                if (_backupConfigured)
                  Text(fleetMfaText('fleet_mfa_backup_configured'))
                else if (widget.enrollBackup) ...[
                  Text(fleetMfaText('fleet_mfa_backup_help')),
                  const SizedBox(height: 12),
                ],
                if (factors != null && _factorId == null && !_backupConfigured)
                  FilledButton(
                    onPressed: _busy ? null : () => _run(_enroll),
                    child: Text(fleetMfaText('fleet_mfa_setup')),
                  ),
                if (_secret case final secret?) ...[
                  Text(fleetMfaText('fleet_mfa_secret_help')),
                  const SizedBox(height: 12),
                  SelectableText(secret),
                  const SizedBox(height: 16),
                ],
                if (factors != null && factors.length > 1)
                  DropdownButton<String>(
                    value: _factorId,
                    isExpanded: true,
                    items: [
                      for (final (index, factor) in factors.indexed)
                        DropdownMenuItem(
                          value: factor.id,
                          child: Text(
                            factor.friendlyName ??
                                '${factor.factorType == FactorType.phone ? tr('phone') : fleetMfaText('fleet_mfa_app')} ${index + 1}',
                          ),
                        ),
                    ],
                    onChanged: _busy ? null : (id) => setState(() {
                      _factorId = id;
                      _challengeId = null;
                      _failed = false;
                      _code.clear();
                    }),
                  ),
                if (_usesPhone)
                  TextButton(
                    onPressed: _busy ? null : () => _run(_sendPhoneCode),
                    child: Text(fleetMfaText('fleet_mfa_send_sms')),
                  ),
                if (readyForCode) ...[
                  TextField(
                    controller: _code,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    autofillHints: const [AutofillHints.oneTimeCode],
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    decoration: InputDecoration(labelText: fleetMfaText('fleet_mfa_code')),
                    onSubmitted: (_) => _run(_verify),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy ? null : () => _run(_verify),
                    child: Text(fleetMfaText('fleet_mfa_verify')),
                  ),
                ],
                if (_failed)
                  Text(
                    fleetMfaText('fleet_mfa_failed'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                if (widget.otherFleets.isNotEmpty)
                  DropdownButton<String>(
                    hint: Text(tr('company')),
                    isExpanded: true,
                    items: [
                      for (final fleet in widget.otherFleets)
                        DropdownMenuItem(
                          value: fleet.companyId,
                          child: Text(fleet.companyName),
                        ),
                    ],
                    onChanged: _busy ? null : (id) {
                      if (id != null) widget.onFleetSelected(id);
                    },
                  ),
                if (!widget.enrollBackup && (factors?.isNotEmpty ?? false))
                  ExpansionTile(
                    title: Text(fleetMfaText('fleet_mfa_recovery_help')),
                    children: [
                      SelectableText('support@flotaryx.com'),
                    ],
                  ),
                TextButton(
                  onPressed: _busy ? null : () => _run(widget.auth.signOut),
                  child: Text(tr('sign_out')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
