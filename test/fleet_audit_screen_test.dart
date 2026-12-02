import 'package:fleetpilot/company/fleet_audit_screen.dart';
import 'package:fleetpilot/data/fleet_audit_event.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

FleetAuditEvent event(int n, {String type = 'issue_status'}) => FleetAuditEvent(
  id: 'event-$n',
  source: 'issue',
  eventType: type,
  subjectId: 'issue-$n',
  previousValue: 'open',
  currentValue: 'closed',
  recordedAt: '2026-12-02T12:00:00.123456+00:00',
);

void main() {
  testWidgets('Loads older events using the last displayed event as cursor', (
    tester,
  ) async {
    final requests = <FleetAuditEvent?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: FleetAuditScreen(
          companyName: 'Fleet A',
          loadEvents: (before) async {
            requests.add(before);
            return before == null
                ? List.generate(51, event)
                : [event(50, type: 'member_removed')];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fleet A'), findsOneWidget);
    expect(find.text('Issue status changed'), findsWidgets);
    expect(requests, [null]);

    final older = find.text('Load older events');
    await tester.scrollUntilVisible(older, 500);
    await tester.tap(older);
    await tester.pumpAndSettle();

    expect(requests, hasLength(2));
    expect(requests.last?.id, 'event-49');
    expect(requests.last?.recordedAt, '2026-12-02T12:00:00.123456+00:00');
    expect(older, findsNothing);
    await tester.scrollUntilVisible(find.text('Member removed'), 250);
  });

  testWidgets('An initial error can be retried without a stale cursor', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: FleetAuditScreen(
          companyName: 'Fleet A',
          loadEvents: (before) async {
            expect(before, isNull);
            if (attempts++ == 0) throw StateError('Temporary error');
            return [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unable to load audit events.'), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('No audit events'), findsOneWidget);
  });
}
