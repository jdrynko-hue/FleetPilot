import 'package:flutter/material.dart';

import '../core/formatters.dart';
import '../core/localization.dart';
import '../data/fleet_audit_event.dart';
import 'fleet_audit_text.dart';

class FleetAuditScreen extends StatefulWidget {
  const FleetAuditScreen({
    required this.companyName,
    required this.loadEvents,
    super.key,
  });

  final String companyName;
  final Future<List<FleetAuditEvent>> Function(FleetAuditEvent? before) loadEvents;

  @override
  State<FleetAuditScreen> createState() => _FleetAuditScreenState();
}

class _FleetAuditScreenState extends State<FleetAuditScreen> {
  static const _pageSize = 50;
  final _events = <FleetAuditEvent>[];
  bool _busy = false;
  bool _failed = false;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool refresh = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
      if (refresh) {
        _events.clear();
        _hasMore = false;
      }
    });
    try {
      final page = await widget.loadEvents(_events.isEmpty ? null : _events.last);
      if (!mounted) return;
      setState(() {
        _events.addAll(page.take(_pageSize));
        _hasMore = page.length > _pageSize;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = fleetAuditText();
    return Scaffold(
      appBar: AppBar(
        title: Text(text.title),
        actions: [
          IconButton(
            tooltip: tr('refresh'),
            onPressed: _busy ? null : () => _load(refresh: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _load(refresh: true),
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          itemCount: _events.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  widget.companyName,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              );
            }
            if (index <= _events.length) {
              final event = _events[index - 1];
              return _AuditTile(
                key: ValueKey('${event.source}:${event.id}'),
                event: event,
                text: text,
              );
            }
            if (_busy) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(),
                ),
              );
            }
            if (_failed || _hasMore) {
              return Column(
                children: [
                  if (_failed) Text(text.failed),
                  TextButton(
                    onPressed: () => _load(),
                    child: Text(_failed ? tr('try_again') : text.loadMore),
                  ),
                ],
              );
            }
            return _events.isEmpty
                ? Center(child: Text(text.empty))
                : const SizedBox.shrink();
          },
        ),
      ),
    );
  }
}

class _AuditTile extends StatelessWidget {
  const _AuditTile({required this.event, required this.text, super.key});

  final FleetAuditEvent event;
  final FleetAuditText text;

  @override
  Widget build(BuildContext context) {
    final previous = event.previousValue;
    final current = event.currentValue;
    final actor = event.actorId;
    return Card(
      child: ExpansionTile(
        title: Text(text.events[event.eventType] ?? event.eventType),
        subtitle: Text([
          formatDateTime(DateTime.tryParse(event.recordedAt)),
          if (previous != null && current != null)
            '${tr(previous)} → ${tr(current)}'
          else if (current != null)
            tr(current),
        ].join(' • ')),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (actor != null) SelectableText('${text.actor}  $actor'),
          SelectableText('${text.subject}  ${event.subjectId}'),
        ],
      ),
    );
  }
}
