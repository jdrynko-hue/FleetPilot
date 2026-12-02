import 'dart:convert';

import 'package:fleetpilot/auth/fleet_owner_mfa_screen.dart';
import 'package:fleetpilot/core/localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('Owner MFA shows support and grants access after a valid code', (
    tester,
  ) async {
    const userId = '00000000-0000-4000-8000-000000000001';
    const factorId = '00000000-0000-4000-8000-000000000002';
    const challengeId = '00000000-0000-4000-8000-000000000003';
    const timestamp = '2026-01-01T00:00:00Z';
    final previousLanguage = AppLocale.language.value;
    AppLocale.language.value = 'en';
    addTearDown(() => AppLocale.language.value = previousLanguage);

    final user = {
      'id': userId,
      'aud': 'authenticated',
      'role': 'authenticated',
      'email': 'owner@example.invalid',
      'created_at': timestamp,
      'app_metadata': {},
      'user_metadata': {},
      'factors': [
        {
          'id': factorId,
          'factor_type': 'totp',
          'status': 'verified',
          'friendly_name': 'Fixture authenticator',
          'created_at': timestamp,
          'updated_at': timestamp,
        },
      ],
    };
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    Map<String, dynamic> session(String assurance) {
      final claims = {
        'sub': userId,
        'aud': 'authenticated',
        'role': 'authenticated',
        'aal': assurance,
        'amr': [
          {'method': assurance == 'aal2' ? 'totp' : 'password', 'timestamp': now},
        ],
        'exp': now + 3600,
      };
      return {
        'access_token': '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
            '${part(claims)}.fixture',
        'token_type': 'bearer',
        'refresh_token': 'disposable-test-only',
        'expires_in': 3600,
        'user': user,
      };
    }

    var challenges = 0;
    var verifications = 0;
    http.Response json(Object data) => http.Response(
      jsonEncode(data),
      200,
      headers: {'content-type': 'application/json'},
    );
    final transport = MockClient((request) async {
      switch (request.url.path) {
        case '/auth/v1/token':
          return json(session('aal1'));
        case '/auth/v1/user':
          return json(user);
        case '/auth/v1/factors/$factorId/challenge':
          challenges++;
          return json({'id': challengeId, 'expires_at': now + 60, 'type': 'totp'});
        case '/auth/v1/factors/$factorId/verify':
          verifications++;
          expect(jsonDecode(request.body), {
            'challenge_id': challengeId,
            'code': '123456',
          });
          return json(session('aal2'));
        default:
          throw StateError('Unexpected mocked route: ${request.url.path}');
      }
    });
    final client = SupabaseClient(
      'https://fleet-test.invalid',
      'mock-only',
      httpClient: transport,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(() async {
      await client.dispose();
      transport.close();
    });
    await tester.runAsync(() => client.auth.signInWithPassword(
      email: 'owner@example.invalid',
      password: 'fixture-only',
    ));

    var verified = 0;
    await tester.pumpWidget(MaterialApp(
      home: FleetOwnerMfaScreen(
        auth: client.auth,
        onVerified: () => verified++,
        otherFleets: const [],
        onFleetSelected: (_) {},
      ),
    ));
    await tester.pumpAndSettle();
    final help = find.text('I can’t access either device');
    expect(help, findsOneWidget);
    await tester.ensureVisible(help);
    await tester.tap(help);
    await tester.pumpAndSettle();
    expect(find.text('support@flotaryx.com'), findsOneWidget);
    expect(challenges, 0);
    expect(verified, 0);

    final code = find.byType(TextField);
    final verify = find.widgetWithText(FilledButton, 'Verify');
    await tester.ensureVisible(code);
    await tester.enterText(code, '12');
    await tester.ensureVisible(verify);
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(challenges, 0);
    expect(verified, 0);

    await tester.enterText(code, '123456');
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(challenges, 1);
    expect(verifications, 1);
    expect(verified, 1);
    expect(
      client.auth.mfa.getAuthenticatorAssuranceLevel().currentLevel,
      AuthenticatorAssuranceLevels.aal2,
    );
  });
}
