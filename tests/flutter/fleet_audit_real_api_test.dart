// Runs explicitly against the disposable Supabase started by market-stage0 CI.
import 'dart:convert';
import 'dart:io';

import 'package:fleetpilot/app.dart';
import 'package:fleetpilot/auth/fleet_owner_mfa_screen.dart';
import 'package:fleetpilot/auth/login_screen.dart';
import 'package:fleetpilot/company/fleet_audit_screen.dart';
import 'package:fleetpilot/core/app_config.dart';
import 'package:fleetpilot/core/localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _LocalAuditBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get overrideHttpClient => false;
}

void main() {
  _LocalAuditBinding();
  final api = Platform.environment['FLOTARYX_DISPOSABLE_API'] ?? '';
  final anon = Platform.environment['FLOTARYX_DISPOSABLE_ANON'] ?? '';
  final fixturePath =
      Platform.environment['FLOTARYX_DISPOSABLE_AUDIT_UI_FIXTURE'] ?? '';
  if (!RegExp(r'^http://127\.0\.0\.1:\d+$').hasMatch(api) ||
      anon.isEmpty ||
      fixturePath.isEmpty ||
      AppConfig.supabaseUrl != api ||
      !AppConfig.isConfigured ||
      !AppConfig.fleetAuditEnabled ||
      !AppConfig.fleetOwnerMfaEnabled) {
    throw StateError('Fleet audit integration requires disposable loopback CI');
  }

  final fixture = jsonDecode(File(fixturePath).readAsStringSync())
      as Map<String, dynamic>;
  late HttpClient transport;
  var initialized = false;

  setUpAll(() async {
    for (final channel in [
      'plugins.flutter.io/shared_preferences',
      'com.llfbandit.app_links/events',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(channel), (call) async {
        return channel == 'plugins.flutter.io/shared_preferences'
            ? (call.method == 'getAll' ? <String, Object>{} : true)
            : null;
      });
    }
    transport = HttpClient()..idleTimeout = Duration.zero;
    await Supabase.initialize(
      url: api,
      publishableKey: anon,
      httpClient: IOClient(transport),
      authOptions: const FlutterAuthClientOptions(
        authFlowType: AuthFlowType.implicit,
        autoRefreshToken: false,
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
      ),
    );
    initialized = true;
  });

  tearDownAll(() async {
    if (initialized) await Supabase.instance.dispose();
    transport.close(force: true);
  });

  testWidgets('Fleet owner sees a real audit event after sign-in and MFA', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    AppLocale.language.value = 'en';

    Future<void> until(bool Function() ready, String phase) async {
      for (var i = 0; i < 250; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump(const Duration(milliseconds: 35));
        final error = tester.takeException();
        if (error != null) throw TestFailure('$phase: $error');
        if (ready()) return;
      }
      throw TestFailure('Timed out: $phase');
    }

    Future<void> see(Finder finder, String phase) =>
        until(() => finder.evaluate().isNotEmpty, phase);

    final auth = Supabase.instance.client.auth;
    await tester.pumpWidget(const FleetPilotApp());
    await see(find.byType(LoginScreen), 'Fleet login');
    await tester.enterText(
      find.byType(TextFormField).at(0), fixture['email'] as String,
    );
    await tester.enterText(
      find.byType(TextFormField).at(1), fixture['password'] as String,
    );
    await tester.tap(find.byType(FilledButton));

    final mfa = find.byType(FleetOwnerMfaScreen);
    await see(mfa, 'password-only owner sees MFA');
    expect(find.byType(FleetAuditScreen), findsNothing);
    expect(find.text('Audit log'), findsNothing);
    expect(auth.mfa.getAuthenticatorAssuranceLevel().currentLevel,
        AuthenticatorAssuranceLevels.aal1);
    final codeInput = find.descendant(of: mfa, matching: find.byType(TextField));
    await see(codeInput, 'enrolled TOTP factor becomes ready');

    final code = await tester.runAsync(() async {
      final result = await Process.run('python3', [
        '-B', '-c',
        '''
import json
import sys
import time
sys.path.insert(0, 'tests')
from fleet_owner_mfa_auth import totp
with open(sys.argv[1], encoding='utf-8') as fixture:
    data = json.load(fixture)
remaining = data['earliest_code_time'] - time.time()
if remaining > 0:
    time.sleep(remaining + 0.25)
print(totp(data['totp']))
''',
        fixturePath,
      ]);
      final digits = (result.stdout as String).trim();
      if (result.exitCode != 0 || !RegExp(r'^\d{6}$').hasMatch(digits)) {
        throw StateError('Could not generate the synthetic TOTP code');
      }
      return digits;
    });
    if (code == null) throw TestFailure('Synthetic TOTP generation failed');
    await tester.enterText(codeInput, code);
    await tester.tap(find.widgetWithText(FilledButton, 'Verify'));

    final company = find.descendant(
      of: find.byType(NavigationRail),
      matching: find.text('Company'),
    ).hitTestable();
    await see(company, 'Fleet navigation becomes available with MFA');
    expect(mfa, findsNothing);
    expect(auth.mfa.getAuthenticatorAssuranceLevel().currentLevel,
        AuthenticatorAssuranceLevels.aal2);
    await tester.tap(company);
    await tester.pump();
    final audit = find.widgetWithText(ListTile, 'Audit log');
    await see(audit, 'Company opens the Fleet audit entry point');
    await tester.ensureVisible(audit);
    await tester.tap(audit);

    final eventId = fixture['event_id'] as String;
    final row = find.byKey(ValueKey('issue:$eventId'));
    await see(row, 'server-generated issue event is rendered');
    expect(find.text('Disposable Fleet MFA'), findsWidgets);
    expect(find.descendant(of: row, matching: find.text('Issue status changed')),
        findsOneWidget);
    await tester.tap(find.descendant(
      of: row, matching: find.text('Issue status changed'),
    ));
    final issueId = fixture['issue_id'] as String;
    await see(find.textContaining(issueId), 'event details identify the seeded issue');
    await tester.runAsync(auth.signOut);
    await see(find.byType(LoginScreen), 'logout returns to sign-in');
    await until(
      () => find.byType(FleetAuditScreen).evaluate().isEmpty,
      'private route is removed after the logout transition',
    );
    expect(auth.currentSession, isNull);
    expect(find.textContaining(issueId), findsNothing);
    print('PASS: real Fleet sign-in, MFA, audit event rendering and logout route removal.');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await Supabase.instance.dispose();
      initialized = false;
      transport.close(force: true);
    });
    await tester.pump();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
