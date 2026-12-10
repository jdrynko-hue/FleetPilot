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

  for (final change in [
    (label: 'same-account sign-in', sessionId: 'new-session', assurance: 'aal2'),
    (label: 'assurance downgrade', sessionId: 'initial-session', assurance: 'aal1'),
  ]) {
    test('A delayed Fleet audit response is discarded after ${change.label}', () async {
      final fixture = _AuditFixture();
      addTearDown(fixture.dispose);
      await fixture.signIn(1);
      final userId = fixture.client.auth.currentUser?.id;
      final pending = FleetRepository(fixture.client).fetchFleetAudit('fleet-a', null);
      final request = await fixture.started.future;

      await fixture.signIn(1, sessionId: change.sessionId, assurance: change.assurance);
      expect(fixture.client.auth.currentUser?.id, userId);
      fixture.complete(request);
      expect(await pending, isEmpty);
    });
  }

  test('A refreshed token in the same Fleet audit session retains its response', () async {
    final fixture = _AuditFixture();
    addTearDown(fixture.dispose);
    await fixture.signIn(1);
    final token = fixture.client.auth.currentSession?.accessToken;
    final pending = FleetRepository(fixture.client).fetchFleetAudit('fleet-a', null);
    final request = await fixture.started.future;

    await fixture.client.auth.refreshSession();
    expect(fixture.client.auth.currentSession?.accessToken, isNot(token));
    fixture.complete(request);
    expect((await pending).single.id, 'event-id');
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
        final claims = {
          'sub': userId,
          'role': 'authenticated',
          'exp': expiry,
          'jti': 'fixture-token-${++_tokenCounter}',
          'session_id': _sessionId,
          'aal': _assurance,
        };
        return _json({
          'access_token': '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
              '${part(claims)}.Zml4dHVyZQ',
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
  int _tokenCounter = 0;
  String _sessionId = '';
  String _assurance = '';

  Future<void> signIn(
    int account, {
    String sessionId = 'initial-session',
    String assurance = 'aal2',
  }) async {
    _account = account;
    _sessionId = sessionId;
    _assurance = assurance;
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
