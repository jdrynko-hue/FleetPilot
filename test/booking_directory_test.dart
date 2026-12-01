import 'package:fleetpilot/core/app_config.dart';
import 'package:fleetpilot/garage/booking_directory_links.dart';
import 'package:fleetpilot/garage/consumer_booking_repository.dart';
import 'package:fleetpilot/garage/consumer_booking_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const workshopId = '708999aa-0000-4000-8000-000000000001';

void main() {
  test('pilot directory is scoped to each explicitly opted-in backend', () {
    const qa = 'https://fyestmquqvkdebxxbcky.supabase.co';
    const production = 'https://wqhymmtiawfwjikdaujo.supabase.co';
    expect(AppConfig.bookingDirectoryEnabledFor(qa, qa: true), isFalse);
    expect(AppConfig.bookingDirectoryEnabledFor(qa, directory: true), isFalse);
    expect(AppConfig.bookingDirectoryEnabledFor(qa, qa: true, directory: true), isTrue);
    expect(AppConfig.bookingDirectoryEnabledFor(production,
      qa: true, directory: true), isFalse);
    expect(AppConfig.bookingDirectoryEnabledFor(qa,
      production: true, productionDirectory: true), isFalse);
    expect(AppConfig.bookingDirectoryEnabledFor(production,
      production: true), isFalse);
    expect(AppConfig.bookingDirectoryEnabledFor(production,
      productionDirectory: true), isFalse);
    expect(AppConfig.bookingDirectoryEnabledFor(production,
      production: true, productionDirectory: true), isTrue);
    expect(isPilotWorkshopPostcode('lu5 4zz'), isTrue);
    expect(isPilotWorkshopPostcode('SW1A 1AA'), isFalse);
  });

  test('public links preserve the workshop and encode the Maps destination', () {
    final direct = workshopBookingLink(
      Uri.parse('https://test.chatgpt.site/booking-recovery-qa/'), workshopId)!;
    expect(direct.path, '/booking-recovery-qa/');
    expect(bookingWorkshopFromUri(direct), workshopId);
    expect(bookingWorkshopFromUri(direct.replace(queryParameters: {
      'portal': 'search', 'workshop': '../../fleet',
    })), isNull);
    expect(workshopBookingLink(Uri.parse('https://example.test/app/'), workshopId), isNull);
    expect(workshopBookingLink(Uri.parse('https://flotaryx.com/app/'), workshopId)?.toString(),
      'https://flotaryx.com/app/?portal=search&workshop=$workshopId');
    expect(workshopBookingLink(Uri.parse('https://flotaryx.com/booking-recovery-qa/'), workshopId), isNull);
    expect(workshopBookingLink(Uri.parse('https://flotaryx.com.example.test/app/'), workshopId), isNull);
    final map = workshopDirections(address: 'QA & Son, Unit 5', postcode: 'LU5 4ZZ', city: 'Dunstable');
    expect(map?.host, 'www.google.com');
    expect(map?.path, '/maps/dir/');
    expect(map?.queryParameters['destination'], 'QA & Son, Unit 5, Dunstable, LU5 4ZZ, UK');
    expect(map?.queryParameters['api'], '1');
    expect(workshopDirections(postcode: 'LU5 4ZZ', city: 'Dunstable'), isNull);
  });

  test('public workshop search preserves the chosen European location', () {
    final poland = workshopMapSearch(
      location: ' 66-400 ', country: ' Polska ', category: 'mechanik samochodowy');
    expect(poland?.host, 'www.google.com');
    expect(poland?.path, '/maps/search/');
    expect(poland?.queryParameters['api'], '1');
    expect(poland?.queryParameters['query'], 'mechanik samochodowy, 66-400, Polska');
    expect(workshopMapSearch(location: 'Köln', country: 'Deutschland')?.queryParameters['query'],
      'car repair, Köln, Deutschland');
    expect(workshopMapSearch(location: '66-400', country: ''), isNull);
    expect(workshopMapSearch(location: '  ', country: 'Polska'), isNull);
  });

  testWidgets('a direct link loads one public card and keeps the booking target', (tester) async {
    String? lookedUp;
    String? selected;
    await tester.pumpWidget(MaterialApp(home: GarageBookingSearchScreen(
      initialWorkshopId: workshopId,
      search: ({city}) async => throw StateError('Legacy endpoint should not be used'),
      directorySearch: ({location, service, workshopId}) async {
        lookedUp = workshopId;
        return const [GarageBookingWorkshop(workspaceId: '708999aa-0000-4000-8000-000000000001',
          name: 'QA Directory Workshop', city: 'Dunstable', country: 'GB',
          timeZone: 'Europe/London', services: ['brakes'],
          address: 'QA Workshop Address', postcode: 'LU5 4ZZ')];
      },
      submit: ({required workspaceId, required customerName, required vehicleMake,
        required vehicleModel, required service, required concern, required desiredStart,
        required requestKey, registration}) async => throw StateError('Sign-in required'),
      onWorkshopSelected: (id, _) => selected = id,
      beforeRequest: () async => false,
    )));
    await tester.pumpAndSettle();
    expect(lookedUp, workshopId);
    expect(find.text('QA Workshop Address, LU5 4ZZ'), findsOneWidget);
    expect(find.byKey(const Key('booking_directions_$workshopId')), findsOneWidget);
    final request = find.byKey(const Key('booking_open_$workshopId'));
    expect(request.hitTestable(), findsOneWidget);
    await tester.tap(request);
    await tester.pumpAndSettle();
    expect(selected, workshopId);
  });
}
