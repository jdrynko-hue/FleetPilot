import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fleetpilot/core/localization.dart';
import 'package:fleetpilot/ecosystem/ecosystem_access.dart';
import 'package:fleetpilot/ecosystem/ecosystem_gate.dart';

void main() {
  setUp(() => AppLocale.language.value='en');
  testWidgets('customer enters bookings without creating a fleet', (tester) async {
    EcosystemDestination? opened;
    await tester.pumpWidget(MaterialApp(home: EcosystemGate(
      loadAccess: () async => const EcosystemAccess(hasFleet:false,garages:[]),
      signOut: () async {}, destinationBuilder: (d) {
        opened=d;return const Scaffold(body:Text('Actual booking destination'));
      })));
    await tester.pumpAndSettle();
    expect(opened, isNull);
    expect(find.text('Flotaryx Fleet'), findsOneWidget);
    expect(find.text('Create a fleet'), findsNothing);
    await tester.tap(find.byKey(const Key('ecosystem_customer')));
    await tester.pumpAndSettle();expect(opened!.module,EcosystemModule.customer);
    expect(find.text('Actual booking destination'),findsOneWidget);
  });
  testWidgets('a stale membership snapshot leaves Fleet navigation available', (tester) async {
    var acceptedInAnotherTab = false;
    await tester.pumpWidget(MaterialApp(home: EcosystemGate(
      loadAccess: () async => const EcosystemAccess(hasFleet: false, garages: []),
      signOut: () async {},
      destinationBuilder: (destination) {
        expect(destination.module, EcosystemModule.fleet);
        return Scaffold(body: Text(acceptedInAnotherTab ? 'Fleet dashboard' : 'Fleet setup'));
      },
    )));
    await tester.pumpAndSettle();
    acceptedInAnotherTab = true;

    expect(find.text('Create a fleet'), findsNothing);
    await tester.tap(find.byKey(const Key('ecosystem_fleet')));
    await tester.pumpAndSettle();

    expect(find.text('Fleet dashboard'), findsOneWidget);
    expect(find.text('Fleet setup'), findsNothing);
  });
  testWidgets('failed refresh hides previous staff access and private errors', (tester) async {
    var fail=false;
    await tester.pumpWidget(MaterialApp(home:EcosystemGate(
      loadAccess: () async {
        if(fail)throw StateError('PRIVATE DATABASE DETAIL');
        return const EcosystemAccess(hasFleet:true,garages:[
          EcosystemDestination(EcosystemModule.workshop,workspaceId:'shop',name:'Private shop')]);
      }, signOut:() async {}, destinationBuilder:(_) => const SizedBox())));
    await tester.pumpAndSettle();expect(find.text('Private shop'),findsOneWidget);
    fail=true;await tester.tap(find.byKey(const Key('ecosystem_refresh')));
    await tester.pumpAndSettle();expect(find.text('Private shop'),findsNothing);
    expect(find.byKey(const Key('ecosystem_customer')),findsNothing);
    expect(find.textContaining('PRIVATE DATABASE DETAIL'),findsNothing);
    fail=false;await tester.tap(find.byKey(const Key('ecosystem_retry')));
    await tester.pumpAndSettle();expect(find.text('Private shop'),findsOneWidget);
  });
  testWidgets('phone layout supports Polish module picker and failed logout', (tester) async {
    AppLocale.language.value='pl';addTearDown(() => AppLocale.language.value='en');
    tester.view.physicalSize=const Size(360,740);tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home:EcosystemGate(
      loadAccess:() async => const EcosystemAccess(hasFleet:false,garages:[]),
      signOut:() async => throw StateError('PRIVATE AUTH DETAIL'),
      destinationBuilder:(_) => const SizedBox())));
    await tester.pumpAndSettle();expect(tester.takeException(),isNull);
    await tester.tap(find.byKey(const Key('ecosystem_logout')));
    await tester.pumpAndSettle();expect(find.textContaining('PRIVATE AUTH DETAIL'),findsNothing);
    expect(find.text('Nie udało się wylogować. Spróbuj ponownie.'),findsOneWidget);
    expect(find.byKey(const Key('ecosystem_customer')),findsOneWidget);
  });
  testWidgets('returning after an account switch never reloads the old picker', (tester) async {
    var current=true;var loads=0;
    await tester.pumpWidget(MaterialApp(home:EcosystemGate(
      isCurrentAccount:()=>current,
      loadAccess:() async {loads++;return const EcosystemAccess(hasFleet:false,garages:[]);},
      signOut:() async {},destinationBuilder:(_)=>Scaffold(
        appBar:AppBar(title:const Text('Customer page')),
        body:const Text('Customer page body')))));
    await tester.pumpAndSettle();await tester.tap(find.byKey(const Key('ecosystem_customer')));
    await tester.pumpAndSettle();current=false;
    await tester.pageBack();await tester.pumpAndSettle();expect(loads,1);
    await tester.tap(find.byKey(const Key('ecosystem_customer')));await tester.pumpAndSettle();
    expect(find.text('Customer page body'),findsNothing);
  });

}
