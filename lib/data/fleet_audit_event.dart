class FleetAuditEvent {
  const FleetAuditEvent({
    required this.id,
    required this.source,
    required this.eventType,
    required this.subjectId,
    required this.recordedAt,
    this.actorId,
    this.previousValue,
    this.currentValue,
  });

  final String id;
  final String source;
  final String eventType;
  final String subjectId;
  final String? actorId;
  final String? previousValue;
  final String? currentValue;

  // Keep the database timestamp intact for the cursor, including microseconds.
  final String recordedAt;

  factory FleetAuditEvent.fromJson(Map<String, dynamic> json) => FleetAuditEvent(
    id: json['id'] as String,
    source: json['source'] as String,
    eventType: json['event_type'] as String,
    subjectId: json['subject_id'] as String,
    actorId: json['actor_id'] as String?,
    previousValue: json['previous_value'] as String?,
    currentValue: json['current_value'] as String?,
    recordedAt: json['recorded_at'] as String,
  );
}
