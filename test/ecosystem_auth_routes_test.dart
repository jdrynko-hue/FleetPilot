import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:fleetpilot/auth/auth_gate.dart';
import 'package:fleetpilot/auth/login_screen.dart';
import 'package:fleetpilot/core/app_config.dart';
import 'package:fleetpilot/ecosystem/ecosystem_gate.dart';
import 'package:fleetpilot/ecosystem/ecosystem_access.dart';
import 'package:fleetpilot/garage/garage_billing_screen.dart';
import 'package:fleetpilot/garage/garage_shell.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var account=1;
  String userId() => '00000000-0000-4000-8000-00000000000$account';
  const workshop = '00000000-0000-4000-8000-000000000101';
  const secondWorkshop = '00000000-0000-4000-8000-000000000102';
  var memberships = <Map<String, Object>>[];
  final entitlementReads = <String>[];
  Map<String, Object> garage(String id, String role) => {
    'user_id': userId(),
    'workspace_id': id,
    'role': role,
    'garage_workspaces': {'name': 'Workshop $id', 'country': 'GB'},
  };
  setUp(() {
    memberships = [];
    entitlementReads.clear();
  });
  setUpAll(() async {
    for(final channel in ['plugins.flutter.io/shared_preferences','com.llfbandit.app_links/events']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(channel),
          (call) async => channel=='plugins.flutter.io/shared_preferences'
            ? (call.method=='getAll' ? <String,Object>{} : true) : null);
    }
    await Supabase.initialize(url:'https://fyestmquqvkdebxxbcky.supabase.co',
      publishableKey:'sb_publishable_mock_only',
      authOptions:const FlutterAuthClientOptions(autoRefreshToken:false,localStorage:EmptyLocalStorage()),
      httpClient:MockClient((request) async {
        if(request.url.path=='/auth/v1/token') {
          final expiry=DateTime.now().millisecondsSinceEpoch~/1000+3600;
          String part(Object v) => base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=','');
          final token='${part({'alg':'HS256','typ':'JWT'})}.${part({'sub':userId(),'role':'authenticated','exp':expiry})}.fixture';
          return http.Response(jsonEncode({'access_token':token,'refresh_token':'mock-refresh',
            'token_type':'bearer','expires_in':3600,'expires_at':expiry,
            'user':{'id':userId(),'aud':'authenticated','role':'authenticated',
              'email':'fixture$account@example.test','created_at':'2026-10-15T00:00:00Z',
              'app_metadata':{},'user_metadata':{'role':'owner'}}}),200,
            headers:{'content-type':'application/json'});
        }
        if(request.url.path=='/auth/v1/logout')return http.Response('{}',200);
        if(request.url.path=='/rest/v1/user_profiles')return http.Response('null',200,request:request,headers:{'content-type':'application/json'});
        if (request.url.path == '/rest/v1/company_members') {
          return http.Response('[]', 200, request: request, headers: {'content-type': 'application/json'});
        }
        if (request.url.path == '/rest/v1/garage_members') {
          return http.Response(jsonEncode(memberships), 200, request: request,
            headers: {'content-type': 'application/json'});
        }
        if (request.url.path == '/rest/v1/rpc/garage_workspace_entitlement') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          entitlementReads.add(body['p_workspace'] as String);
          return http.Response('{"entitled":true,"status":"trialing","currency":"gbp"}',
            200, request: request, headers: {'content-type': 'application/json'});
        }
        throw StateError('Unexpected mocked request');
      }));
  });
  tearDownAll(() async => Supabase.instance.dispose());
  Future<void> login() => Supabase.instance.client.auth.signInWithPassword(
    email:'fixture$account@example.test',password:'mock-only-password').then((_) {});
  Future<void> openPrivate(WidgetTester tester) async {
    if (AppConfig.ecosystemEnabled) {
      // MockClient-backed membership requests need an actual asynchronous
      // event-loop turn: pumpAndSettle alone can leave FutureBuilder loading.
      final verified = await tester.runAsync(() =>
        EcosystemAccessRepository.forClient(Supabase.instance.client).load());
      expect(verified, isNotNull);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ecosystem_customer')), findsOneWidget);
      await tester.tap(find.byKey(const Key('ecosystem_customer')));
      await tester.pumpAndSettle();
    }
    final context=tester.element(find.byType(AuthGate, skipOffstage:false));
    Navigator.of(context).push<void>(MaterialPageRoute<void>(builder:(_)=>
      const Scaffold(body:Text('Previous account private data'))));
    await tester.pumpAndSettle();
    expect(find.text('Previous account private data'),findsOneWidget);
  }
  testWidgets('logout clears a pushed private route and shows normal login', (tester) async {
    account=1;await tester.runAsync(login);await tester.pumpWidget(const MaterialApp(home:AuthGate()));
    await tester.pumpAndSettle();
    if(AppConfig.ecosystemEnabled)expect(find.byType(EcosystemGate),findsOneWidget);
    await openPrivate(tester);
    await tester.runAsync(() => Supabase.instance.client.auth.signOut());await tester.pumpAndSettle();
    expect(find.text('Previous account private data'),findsNothing);
    expect(find.byType(LoginScreen),findsOneWidget);
  }, timeout: const Timeout(Duration(seconds:45)));
  testWidgets('switching accounts cannot leave another account route open', (tester) async {
    account=1;await tester.runAsync(login);await tester.pumpWidget(const MaterialApp(home:AuthGate()));
    await tester.pumpAndSettle();await openPrivate(tester);
    account=2;await tester.runAsync(login);await tester.pumpAndSettle();
    expect(find.text('Previous account private data'),findsNothing);
    expect(find.byType(AuthGate),findsOneWidget);
    if(AppConfig.ecosystemEnabled)expect(find.byType(EcosystemGate),findsOneWidget);
  }, timeout: const Timeout(Duration(seconds:45)));

  Future<void> showCheckoutReturn(WidgetTester tester, String outcome) async {
    await tester.runAsync(login);
    final launch = Uri.parse(
      'https://flotaryx.com/app/?portal=garage&garage_billing=$outcome&session_id=fixture',
    );
    await tester.pumpWidget(MaterialApp(home: AuthGate(launchUri: launch)));
  }

  Future<void> waitForPage(WidgetTester tester, Finder page) async {
    for (var i = 0; i < 10 && page.evaluate().isEmpty; i++) {
      // The Supabase JSON worker needs a real async turn between frames.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(page, findsOneWidget);
    await tester.pumpAndSettle();
  }

  final returned = find.byKey(const Key('garage_billing_returned'));

  testWidgets('successful Garage Checkout opens the owner subscription once', (tester) async {
    memberships = [garage(workshop, 'owner')];
    await showCheckoutReturn(tester, 'success');
    await waitForPage(tester, returned);
    expect(find.byType(GarageBillingScreen), findsOneWidget);
    expect(entitlementReads, [workshop]);

    await tester.pageBack();
    await waitForPage(tester, find.byType(GarageShell));
    await tester.pageBack();
    final garageTile = find.byKey(const Key('ecosystem_$workshop'));
    await waitForPage(tester, garageTile);
    await tester.tap(garageTile);
    await waitForPage(tester, find.byType(GarageShell));
    expect(find.byType(GarageBillingScreen), findsNothing);
    expect(entitlementReads, [workshop]);
  }, skip: !AppConfig.garageBillingEnabled);

  testWidgets('Checkout return waits for a workshop choice when the owner has two', (tester) async {
    memberships = [garage(workshop, 'owner'), garage(secondWorkshop, 'owner')];
    await showCheckoutReturn(tester, 'success');
    final selected = find.byKey(const Key('ecosystem_$secondWorkshop'));
    await waitForPage(tester, selected);
    expect(entitlementReads, isEmpty);
    await tester.tap(selected);
    await waitForPage(tester, returned);
    expect(entitlementReads, [secondWorkshop]);
  }, skip: !AppConfig.garageBillingEnabled);

  for (final (role, outcome) in [('owner', 'cancel'), ('service_adviser', 'success')]) {
    testWidgets('Garage Checkout return $role/$outcome leaves the workshop open', (tester) async {
      memberships = [garage(workshop, role)];
      await showCheckoutReturn(tester, outcome);
      await waitForPage(tester, find.byType(GarageShell));
      expect(find.byType(GarageBillingScreen), findsNothing);
      expect(entitlementReads, isEmpty);
    }, skip: !AppConfig.garageBillingEnabled);
  }
}
