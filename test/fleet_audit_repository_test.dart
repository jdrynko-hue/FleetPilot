import 'dart:async';
import 'dart:convert';

import 'package:fleetpilot/data/fleet_audit_event.dart';
import 'package:fleetpilot/data/fleet_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('Audit cursor preserves the wire timestamp and source', () async {
    final fixture = _AuditFixture();
    addTearDown(fixture.dispose);
    await fixture.signIn(1);
    final pending = FleetRepository(fixture.client).fetchFleetAudit(
      'fleet-a',
      const FleetAuditEvent(
        id: 'cursor-id',
        source: 'role',
        eventType: 'role_changed',
        subjectId: 'member-id',
        recordedAt: '2026-12-02T12:34:56.123456+00:00',
      ),
    );
    final request = await fixture.started.future;
    expect(jsonDecode(request.body), {
      'p_company_id': 'fleet-a',
      'p_before_at': '2026-12-02T12:34:56.123456+00:00',
      'p_before_id': 'cursor-id',
      'p_before_source': 'role',
    });
    fixture.complete(request);
    final events = await pending;
    expect(events.single.eventType, 'issue_status');
    expect(events.single.subjectId, 'private-synthetic-issue');
  });

  test('A delayed Fleet audit response is discarded after an account switch', () async {
    final fixture = _AuditFixture();
    addTearDown(fixture.dispose);
    await fixture.signIn(1);
    final pending = FleetRepository(fixture.client).fetchFleetAudit('fleet-a', null);
    final request = await fixture.started.future;
    await fixture.signIn(2);
    fixture.complete(request);
    expect(await pending, isEmpty);
  });
}

class _AuditFixture {
  _AuditFixture() {
    transport = MockClient((request) async {
      if (request.url.path == '/auth/v1/token') {
        final expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
        final userId = '00000000-0000-4000-8000-00000000000$_account';
        String part(Object value) =>
            base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
        return _json({
          'access_token': '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
              '${part({'sub': userId, 'role': 'authenticated', 'exp': expiry})}.fixture',
          'refresh_token': 'fixture-only',
          'token_type': 'bearer',
          'expires_in': 3600,
          'user': {
            'id': userId,
            'aud': 'authenticated',
            'role': 'authenticated',
            'created_at': '2026-12-02T00:00:00Z',
            'app_metadata': {},
            'user_metadata': {},
          },
        }, request);
      }
      expect(request.url.path, '/rest/v1/rpc/list_fleet_audit');
      started.complete(request);
      return response.future;
    });
    client = SupabaseClient(
      'https://fleet-test.invalid',
      'fixture-only',
      httpClient: transport,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
  }

  late final MockClient transport;
  late final SupabaseClient client;
  final started = Completer<http.Request>();
  final response = Completer<http.Response>();
  int _account = 1;

  Future<void> signIn(int account) async {
    _account = account;
    await client.auth.signInWithPassword(
      email: 'fixture$account@example.invalid',
      password: 'fixture-only',
    );
  }

  void complete(http.Request request) => response.complete(http.Response(
    jsonEncode([
      {
        'id': 'event-id',
        'source': 'issue',
        'event_type': 'issue_status',
        'subject_id': 'private-synthetic-issue',
        'recorded_at': '2026-12-02T12:00:00.123456+00:00',
      },
    ]),
    200,
    request: request,
    headers: {'content-type': 'application/json'},
  ));

  Future<void> dispose() async {
    await client.dispose();
    transport.close();
  }

  http.Response _json(Object body, http.Request request) => http.Response(
    jsonEncode(body),
    200,
    request: request,
    headers: {'content-type': 'application/json'},
  );
}
