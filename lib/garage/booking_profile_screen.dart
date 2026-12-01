import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_ui_text.dart';
import '../core/localization.dart';
import 'booking_directory_links.dart';
import 'booking_status_text.dart';
import 'consumer_booking_repository.dart';
import 'garage_ui_text.dart';
import 'profile_visibility_text.dart';
import 'workshop_time_zone.dart';

typedef BookingProfileSaver = Future<bool> Function({required String city,
  required String timeZone, required List<String> services,
  required int durationMinutes, required bool listed});
typedef BookingDirectoryProfileSaver = Future<bool> Function({required String city,
  required String timeZone, required List<String> services, required int durationMinutes,
  required bool listed, required String address, required String postcode});

/// Owner-only QA configuration. A public listing never promises a free slot.
class GarageBookingProfileScreen extends StatefulWidget {
  const GarageBookingProfileScreen({required this.load, required this.save,
    this.initialTimeZone = 'Europe/London', this.saveDirectory, this.bookingLink, super.key});
  factory GarageBookingProfileScreen.forRepository({required GarageBookingRepository repository,
      required String workspaceId, String? country, Uri? directoryBase}) {
    final link = directoryBase == null ? null : workshopBookingLink(directoryBase, workspaceId);
    return GarageBookingProfileScreen(
    initialTimeZone: suggestedWorkshopTimeZone(country),
    bookingLink: link,
    load: () => repository.profile(workspaceId, useDirectory: link != null),
    saveDirectory: link == null ? null :
      ({required city, required timeZone, required services, required durationMinutes,
        required listed, required address, required postcode}) => repository.configure(
          workspaceId: workspaceId, city: city, timeZone: timeZone, services: services,
          durationMinutes: durationMinutes, listed: listed, useDirectory: true,
          address: address, postcode: postcode),
    save: ({required city, required timeZone, required services,
      required durationMinutes, required listed}) => repository.configure(
        workspaceId: workspaceId, city: city, timeZone: timeZone,
        services: services, durationMinutes: durationMinutes, listed: listed));
  }
  final Future<GarageBookingProfile?> Function() load;
  final BookingProfileSaver save;
  final BookingDirectoryProfileSaver? saveDirectory;
  final Uri? bookingLink;
  final String initialTimeZone;
  @override
  State<GarageBookingProfileScreen> createState() => _ProfileState();
}

class _ProfileState extends State<GarageBookingProfileScreen> {
  final _city = TextEditingController();
  final _zone = TextEditingController();
  final _address = TextEditingController();
  final _postcode = TextEditingController();
  Set<String> _services = {};
  int _duration = 60;
  bool _listed = false;
  bool _savedListed = false;
  bool _savedHasAddress = false;
  bool _busy = true;
  bool _loaded = false;
  bool _uncertain = false;
  bool _confirming = false;
  String? _notice;
  int _version = 0;
  int _scope = 0;
  @override
  void initState() { super.initState(); _load(); }
  @override
  void didUpdateWidget(covariant GarageBookingProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.load != widget.load || oldWidget.save != widget.save ||
        oldWidget.saveDirectory != widget.saveDirectory || oldWidget.bookingLink != widget.bookingLink ||
        oldWidget.initialTimeZone != widget.initialTimeZone) {
      _scope++; _load();
    }
  }
  @override
  void dispose() {
    _scope++; _version++; _city.dispose(); _zone.dispose();
    _address.dispose(); _postcode.dispose(); super.dispose();
  }

  Future<void> _load() async {
    final version = ++_version;
    final load = widget.load;
    setState(() {
      _busy = true; _loaded = false; _notice = null;
      _city.clear(); _zone.clear(); _services = {}; _listed = false; _duration = 60;
      _address.clear(); _postcode.clear();
    });
    try {
      final profile = await load();
      if (!mounted || version != _version) return;
      setState(() {
        _city.text = profile?.city ?? '';
        _zone.text = profile?.timeZone ?? widget.initialTimeZone;
        _address.text = profile?.address ?? '';
        _postcode.text = profile?.postcode ?? '';
        _services = profile?.services.toSet() ?? {};
        _duration = profile?.durationMinutes ?? 60;
        _listed = profile?.listed ?? false;
        _savedListed = _listed;
        _savedHasAddress = profile?.address != null && profile?.postcode != null;
        _loaded = true; _uncertain = false;
      });
    } catch (_) {
      if (mounted && version == _version) setState(() => _notice = GarageUiText.get('accessFailed'));
    } finally {
      if (mounted && version == _version) setState(() => _busy = false);
    }
  }

  bool get _valid => _city.text.trim().length >= 2 && _city.text.trim().length <= 80 &&
      _zone.text.trim().isNotEmpty && _zone.text.trim().length <= 100 &&
      _services.isNotEmpty && _validDirectoryAddress;

  bool get _validDirectoryAddress => widget.saveDirectory == null ||
      (_address.text.trim().isEmpty && _postcode.text.trim().isEmpty) ||
      (_address.text.trim().length >= 4 && _address.text.trim().length <= 160 &&
       isPilotWorkshopPostcode(_postcode.text));

  bool _current(int scope, int version) =>
      mounted && scope == _scope && version == _version;

  Future<void> _save(int scope, int version) async {
    if (!_current(scope, version) || _busy || _confirming ||
        !_loaded || _uncertain || !_valid) return;
    final save = widget.save;
    final saveDirectory = widget.saveDirectory;
    final city = _city.text.trim(), zone = _zone.text.trim();
    final address = _address.text.trim(), postcode = _postcode.text.trim();
    final services = List<String>.unmodifiable(_services);
    final duration = _duration, listed = _listed;
    _confirming = true;
    bool? confirmed;
    try {
    confirmed = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
      title: Text(GarageUiText.get('bookingProfile')),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
        children: [Text(GarageUiText.get('bookingProfileHint')),
          const SizedBox(height: 12),
          Text('${GarageUiText.get('bookingTimeZone')}: $zone'),
          Text('${GarageUiText.get('bookingListed')}: ${listed ? tr('active') : tr('inactive')}'),
          if (listed && address.isNotEmpty) Text('$address, $postcode'),
        ]),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false),
        child: Text(GarageUiText.get('quoteBack'))),
        FilledButton(key: const Key('booking_profile_confirm'),
          onPressed: () => Navigator.pop(c, true),
          child: Text(GarageUiText.get('bookingSave')))]));
    } finally {
      _confirming = false;
    }
    if (!mounted || scope != _scope || version != _version || confirmed != true || _busy) return;
    setState(() { _busy = true; _notice = null; });
    try {
      final saved = saveDirectory == null
          ? await save(city: city, timeZone: zone, services: services,
              durationMinutes: duration, listed: listed)
          : await saveDirectory(city: city, timeZone: zone, services: services,
              durationMinutes: duration, listed: listed, address: address, postcode: postcode);
      if (!saved) throw const FormatException('Save not confirmed');
      if (!mounted || scope != _scope) return;
      await _load();
      if (mounted && scope == _scope && _loaded) {
        setState(() => _notice = GarageUiText.get('bookingSaved'));
      }
    } catch (_) {
      if (mounted && scope == _scope) setState(() {
        _uncertain = true; _loaded = false;
        _city.clear(); _zone.clear(); _services = {}; _listed = false;
        _address.clear(); _postcode.clear();
        _notice = GarageUiText.get('bookingSaveUncertain');
      });
    } finally {
      if (mounted && scope == _scope) setState(() => _busy = false);
    }
  }

  Future<void> _copyBookingLink(Uri link) async {
    await Clipboard.setData(ClipboardData(text: link.toString()));
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      authText('Booking link copied.', 'Skopiowano link do rezerwacji.'),
    )));
  }

  @override
  Widget build(BuildContext context) {
    final scope = _scope;
    final version = _version;
    final enabled = !_busy && _loaded && !_uncertain;
    return Scaffold(appBar: AppBar(title: Text(GarageUiText.get('bookingProfile')),
      actions: [IconButton(key: const Key('booking_profile_reload'),
        onPressed: _busy ? null : () {
          if (_current(scope, version)) _load();
        }, icon: const Icon(Icons.refresh))]),
      body: SafeArea(child: _busy ? const Center(child: CircularProgressIndicator())
        : ListView(padding: const EdgeInsets.all(20), children: [
          Text(GarageUiText.get('bookingProfileHint')),
          if (_notice != null) Text(_notice!, key: const Key('booking_profile_notice')),
          if (_loaded) ...[
            Padding(padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(BookingVisibilityText.saved(_savedListed),
                key: const Key('booking_profile_saved_visibility'))),
            TextField(key: const Key('booking_profile_city'), controller: _city,
              enabled: enabled, maxLength: 80, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: tr('city'))),
            TextField(key: const Key('booking_profile_zone'), controller: _zone,
              enabled: enabled, maxLength: 100, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: GarageUiText.get('bookingTimeZone'),
                hintText: widget.initialTimeZone)),
            if (widget.saveDirectory != null) ...[
              TextField(key: const Key('booking_profile_address'), controller: _address,
                enabled: enabled, maxLength: 160, onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: authText(
                  'Public workshop address', 'Publiczny adres warsztatu'))),
              TextField(key: const Key('booking_profile_postcode'), controller: _postcode,
                enabled: enabled, maxLength: 8, onChanged: (_) => setState(() {}),
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: authText('Workshop postcode', 'Kod pocztowy warsztatu'),
                  helperText: authText('Visible when listed. Pilot districts LU1–LU7.',
                    'Widoczny po publikacji profilu. Obszar pilotażu: LU1–LU7.'))),
              if (_savedListed && _savedHasAddress)
                if (widget.bookingLink case final link?)
                  OutlinedButton.icon(
                    onPressed: () => _copyBookingLink(link),
                    icon: const Icon(Icons.link),
                    label: Text(authText('Copy booking link', 'Skopiuj link do rezerwacji')),
                  ),
            ],
            Wrap(spacing: 8, children: [for (final service in GarageBookingService.values)
              FilterChip(key: Key('booking_profile_service_$service'),
                label: Text(bookingServiceLabel(service)), selected: _services.contains(service),
                onSelected: enabled ? (selected) => setState(() {
                  if (selected) { _services.add(service); } else { _services.remove(service); }
                }) : null)]),
            DropdownButtonFormField<int>(key: const Key('booking_profile_duration'),
              initialValue: _duration, decoration: const InputDecoration(labelText: 'min'),
              items: [for (final value in [30, 60, 90, 120]) DropdownMenuItem(value: value, child: Text('$value min'))],
              onChanged: enabled ? (value) { if (value != null) setState(() => _duration = value); } : null),
            SwitchListTile(key: const Key('booking_profile_listed'), value: _listed,
              title: Text(GarageUiText.get('bookingListed')),
              onChanged: enabled ? (value) => setState(() => _listed = value) : null),
            FilledButton(key: const Key('booking_profile_save'),
              onPressed: enabled && _valid ? () => _save(scope, version) : null,
              child: Text(GarageUiText.get('bookingSave'))),
          ],
        ])));
  }
}
