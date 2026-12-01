import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:url_launcher/url_launcher.dart';
import '../auth/auth_ui_text.dart';
import '../auth/billing_markets.dart';
import '../core/localization.dart';

import 'consumer_booking_repository.dart';
import 'booking_status_text.dart';
import 'booking_time_text.dart';
import 'booking_local_start.dart';
import 'garage_ui_text.dart';
import 'booking_request_review.dart';
import 'booking_recovery_journal.dart';
import 'booking_directory_links.dart';

typedef BookingSearch = Future<List<GarageBookingWorkshop>> Function({String? city});
typedef BookingDirectorySearch = Future<List<GarageBookingWorkshop>> Function({
  String? location, String? service, String? workshopId,
});
typedef BookingSubmit = Future<String> Function({
  required String workspaceId, required String customerName,
  required String vehicleMake, required String vehicleModel,
  required String service, required String concern,
  required DateTime desiredStart, required String requestKey, String? registration,
});
typedef BookingTimePicker = Future<DateTime?> Function(BuildContext context);
typedef BookingPendingRead = List<PendingBookingRequest> Function();
typedef BookingResolve = Future<BookingRecoveryOutcome> Function(PendingBookingRequest request);
enum BookingRequestExit { bookings }

/// Staging only. No production Fleet navigation or guaranteed availability.
class GarageBookingSearchScreen extends StatefulWidget {
  const GarageBookingSearchScreen({
    required this.search, required this.submit,
    this.pickTime = pickBookingTime, this.beforeRequest, this.onWorkshopSelected,
    this.initialCity, this.initialWorkshopId, this.onViewBookings, super.key,
    this.pendingRequests, this.resolveRequest, this.directorySearch,
  });

  factory GarageBookingSearchScreen.forRepository(
    GarageBookingRepository repository, {Key? key, String? initialCity, String? initialWorkshopId,
      VoidCallback? onViewBookings, bool useDirectory = false}) =>
      GarageBookingSearchScreen(
        key: key, initialCity: initialCity, initialWorkshopId: initialWorkshopId,
        onViewBookings: onViewBookings, search: repository.findWorkshops,
        submit: repository.request,
        directorySearch: useDirectory ? repository.searchDirectory : null,
        pendingRequests: repository.recoveryJournal == null ? null : repository.pendingRequests,
        resolveRequest: repository.recoveryJournal == null ? null : repository.resolvePendingRequest);

  final BookingSearch search;
  final BookingDirectorySearch? directorySearch;
  final BookingSubmit submit;
  final BookingTimePicker pickTime;
  final Future<bool> Function()? beforeRequest;
  final void Function(String workspaceId, String city)? onWorkshopSelected;
  final String? initialCity;
  final String? initialWorkshopId;
  final VoidCallback? onViewBookings;
  final BookingPendingRead? pendingRequests;
  final BookingResolve? resolveRequest;

  @override
  State<GarageBookingSearchScreen> createState() => _GarageBookingSearchState();
}

class _GarageBookingSearchState extends State<GarageBookingSearchScreen> {
  final _city = TextEditingController();
  final _searchCountry = TextEditingController();
  final _scroll = ScrollController();
  List<GarageBookingWorkshop> _shops = const [];
  String _serviceFilter = '';
  String _countryFilter = '';
  bool _showSearchFields = true;
  bool _searched = false;
  int _scope = 0;
  bool _busy = false;
  bool _opening = false;
  String? _error;
  int _generation = 0;
  List<PendingBookingRequest> _pending = const [];
  bool _recoveryUnavailable = false;
  bool _resolving = false;
  bool _resolutionFailed = false;
  BookingRecoveryOutcome? _recovered;
  bool get _recoveryBlocked => _recoveryUnavailable || _pending.isNotEmpty;

  void _loadPending() {
    try {
      _pending = widget.pendingRequests?.call() ?? const [];
      _recoveryUnavailable = false;
    } catch (_) {
      _pending = const [];
      _recoveryUnavailable = true;
    }
  }

  List<String> get _countries => _shops.map((shop) => shop.country.trim().toUpperCase())
      .toSet().toList()..sort();
  List<GarageBookingWorkshop> get _visibleShops => _shops.where((shop) =>
      (_serviceFilter.isEmpty || shop.services.contains(_serviceFilter)) &&
      (_countryFilter.isEmpty || shop.country.trim().toUpperCase() == _countryFilter)).toList();

  @override
  void initState() {
    super.initState();
    _loadPending();
    _restoreInitialIntent();
  }

  void _restoreInitialIntent() {
    _showSearchFields = widget.directorySearch == null || widget.initialWorkshopId == null;
    final city = widget.initialCity?.trim();
    if (city != null && city.length <= 80) _city.text = city;
    if (widget.initialWorkshopId != null) {
      final generation = _generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _generation) {
          _search(workshopId: widget.initialWorkshopId);
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant GarageBookingSearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.search != widget.search ||
        oldWidget.directorySearch != widget.directorySearch ||
        oldWidget.submit != widget.submit ||
        oldWidget.pickTime != widget.pickTime ||
        oldWidget.beforeRequest != widget.beforeRequest ||
        oldWidget.onWorkshopSelected != widget.onWorkshopSelected ||
        oldWidget.onViewBookings != widget.onViewBookings ||
        oldWidget.pendingRequests != widget.pendingRequests ||
        oldWidget.resolveRequest != widget.resolveRequest ||
        oldWidget.initialCity != widget.initialCity ||
        oldWidget.initialWorkshopId != widget.initialWorkshopId) {
      // Repository callbacks define the authenticated directory scope.
      // Invalidate old in-flight results and never show another scope's shops.
      _generation++;
      _scope++;
      _shops = const [];
      _searched = false;
      _serviceFilter = '';
      _countryFilter = '';
      _city.clear();
      _searchCountry.clear();
      _error = null;
      _busy = false;
      _opening = false;
      _resolving = false;
      _resolutionFailed = false;
      _recovered = null;
      _loadPending();
      _restoreInitialIntent();
    }
  }

  @override
  void dispose() {
    _generation++;
    _city.dispose();
    _searchCountry.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _search({String? workshopId}) async {
    if (!mounted || _busy || _resolving) return;
    final city = _city.text.trim();
    if (city.isNotEmpty && city.length < 2) {
      setState(() {
        _shops = const []; _searched = false;
        _error = 'bookingSearchShortCity';
      });
      return;
    }
    final gen = ++_generation;
    _opening = false;
    final search = widget.search;
    final directorySearch = widget.directorySearch;
    setState(() { _busy = true; _shops = const []; _searched = false; _error = null; });
    try {
      final location = city.isEmpty ? null : city;
      final result = directorySearch == null
          ? await search(city: location)
          : await directorySearch(location: location, workshopId: workshopId,
              service: _serviceFilter.isEmpty ? null : _serviceFilter);
      if (!mounted || gen != _generation) return;
      setState(() {
        // The guest selection is navigation intent only. Re-query public
        // listings after login; never reuse a stale workshop/profile object.
        final ordered = [...result];
        final selected = ordered.indexWhere((shop) => shop.workspaceId == widget.initialWorkshopId);
        if (selected > 0) ordered.insert(0, ordered.removeAt(selected));
        _shops = List.unmodifiable(ordered);
        if (!_countries.contains(_countryFilter)) _countryFilter = '';
        _searched = true;
        if (result.isEmpty) {
          _error = 'bookingSearchEmpty';
        }
      });
    } catch (_) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _shops = const [];
        _searched = false;
        _error = 'bookingSearchFailed';
      });
    } finally {
      if (mounted && gen == _generation) setState(() => _busy = false);
    }
  }

  Uri? get _externalSearch => workshopMapSearch(location: _city.text,
      country: _searchCountry.text, category: authText('car repair', 'mechanik samochodowy'));

  Future<void> _openMaps(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The user can retry from the same card.
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(authText('Could not open Google Maps.', 'Nie udało się otworzyć Map Google.')),
    ));
  }

  Future<void> _open(GarageBookingWorkshop shop) async {
    if (_busy || _opening || _resolving) return;
    _loadPending();
    if (_recoveryBlocked) { setState(() {}); return; }
    final generation = _generation;
    var handedOff = false;
    setState(() => _opening = true);
    try {
      widget.onWorkshopSelected?.call(shop.workspaceId, _city.text.trim());
      final allowed = widget.beforeRequest == null || await widget.beforeRequest!();
      if (!mounted || generation != _generation) return;
      if (!allowed) {
        // Login handoff may still be animating out. Keep this intent locked;
        // only an explicit new search or a new scope can start another one.
        handedOff = true;
        return;
      }
      final viewBookings = widget.onViewBookings;
      final result = await Navigator.of(context).push<BookingRequestExit>(MaterialPageRoute(
        builder: (_) => GarageBookingRequestScreen(
          shop: shop, submit: widget.submit, pickTime: widget.pickTime,
          canViewBookings: viewBookings != null,
          canRecover: widget.resolveRequest != null),
      ));
      if (!mounted || generation != _generation) return;
      _loadPending();
      if (result == BookingRequestExit.bookings && viewBookings != null) {
        viewBookings();
      } else {
        await _search(workshopId: _showSearchFields ? null : widget.initialWorkshopId);
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = 'bookingSearchFailed');
      }
    } finally {
      if (mounted && generation == _generation && !handedOff) {
        setState(() => _opening = false);
      }
    }
  }

  Future<void> _resolve() async {
    final resolve = widget.resolveRequest;
    if (_resolving || _busy || _opening || _pending.isEmpty || resolve == null) return;
    final generation = _generation;
    final marker = _pending.first;
    setState(() { _resolving = true; _resolutionFailed = false; _recovered = null; });
    try {
      final outcome = await resolve(marker);
      if (!mounted || generation != _generation) return;
      setState(() { _recovered = outcome; _loadPending(); });
      // The pending card can shrink after resolution. Keep its result visible
      // instead of leaving the viewport below it on a narrow mobile screen.
      if (_scroll.hasClients) _scroll.jumpTo(0);
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _resolutionFailed = true);
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _resolving = false);
    }
  }

  List<Widget> _recoveryWidgets() => [
    if (_recoveryUnavailable) ...[
      Text(GarageUiText.get('bookingRecoveryStorage'), key: const Key('booking_recovery_storage')),
      OutlinedButton(key: const Key('booking_recovery_refresh'),
        onPressed: _resolving ? null : () => setState(_loadPending),
        child: Text(GarageUiText.get('retry'))),
    ],
    if (_pending.isNotEmpty) Card(key: const Key('booking_pending_recovery'),
      child: Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(GarageUiText.get('bookingRecoveryNeeded')),
          if (_resolutionFailed) Text(GarageUiText.get('bookingRecoveryFailed'),
            key: const Key('booking_recovery_error')),
          FilledButton(key: const Key('booking_recovery_resolve'),
            onPressed: _resolving || _busy || _opening ? null : _resolve,
            child: Text(GarageUiText.get(_resolving ? 'bookingRecoveryChecking' : 'bookingRecoveryCheck'))),
        ]))),
    if (_recovered case final BookingRecoveryOutcome outcome) ...[
      Text(outcome.wasRecorded
        ? GarageUiText.format('bookingRecoveryRecorded', {'status': bookingStatusLabel(outcome.status!)})
        : GarageUiText.get('bookingRecoveryNotReceived'), key: const Key('booking_recovery_outcome')),
      if (outcome.wasRecorded && widget.onViewBookings != null)
        _recoveryHistoryButton(),
    ],
  ];

  Widget _recoveryHistoryButton() {
    final generation = _generation;
    final show = widget.onViewBookings;
    return OutlinedButton(key: const Key('booking_recovery_history'),
      onPressed: _resolving || _opening ? null : () {
        if (!mounted || generation != _generation || _opening || show == null) return;
        setState(() => _opening = true);
        show();
      },
      child: Text(GarageUiText.get('myBookings')));
  }

  @override
  Widget build(BuildContext context) {
    final mapSearch = _externalSearch;
    return Scaffold(
    appBar: AppBar(title: Text(GarageUiText.get('findWorkshop'))),
    body: SafeArea(child: ListView(controller: _scroll, padding: const EdgeInsets.all(16),
      children: [
        ..._recoveryWidgets(),
        Text(GarageUiText.get('bookingSearchHint'),
            key: const Key('booking_not_guaranteed')),
        if (!_showSearchFields)
          TextButton(
            onPressed: () => setState(() => _showSearchFields = true),
            child: Text(authText('Search other workshops', 'Szukaj innych warsztatów')),
          ),
        if (_showSearchFields) ...[
          const SizedBox(height: 16),
          if (widget.directorySearch != null) ...[
            TextField(key: const Key('booking_map_country'),
              controller: _searchCountry, maxLength: 80,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(border: const OutlineInputBorder(),
                labelText: tr('country'))),
            const SizedBox(height: 8),
          ],
          TextField(key: const Key('booking_search_city'),
            controller: _city, maxLength: 80,
            onChanged: widget.directorySearch == null ? null : (_) => setState(() {}),
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: widget.directorySearch == null
                  ? GarageUiText.get('bookingSearchCity')
                  : authText('Town or postcode', 'Miasto lub kod pocztowy'))),
          if (widget.directorySearch != null) ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const Key('booking_map_search'),
              icon: const Icon(Icons.map_outlined),
              onPressed: mapSearch == null ? null : () => _openMaps(mapSearch),
              label: Text(authText('Search in Google Maps', 'Szukaj w Mapach Google')),
            ),
            const SizedBox(height: 16),
          ],
          KeyedSubtree(key: ValueKey(_scope), child: DropdownButtonFormField<String>(
            key: const Key('booking_search_service'),
            initialValue: _serviceFilter,
            isExpanded: true,
            decoration: InputDecoration(border: const OutlineInputBorder(),
              labelText: GarageUiText.get('bookingSearchService')),
            items: [
              DropdownMenuItem(value: '', child: Text(
                GarageUiText.get('bookingSearchAllServices'), overflow: TextOverflow.ellipsis)),
              for (final code in GarageBookingService.values)
                DropdownMenuItem(value: code, child: Text(
                  bookingServiceLabel(code), overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _busy ? null : (value) {
              final refresh = _searched && widget.directorySearch != null;
              setState(() => _serviceFilter = value ?? '');
              if (refresh) _search();
            },
          )),
          const SizedBox(height: 12),
          if (widget.directorySearch == null)
            FilledButton(key: const Key('booking_search_submit'),
              onPressed: _busy || _resolving ? null : _search,
              child: Text(GarageUiText.get('bookingSearchAction')))
          else
            OutlinedButton(key: const Key('booking_search_submit'),
              onPressed: _busy || _resolving ? null : _search,
              child: Text(authText(
                'Search bookable Flotaryx workshops', 'Szukaj warsztatów z rezerwacją we Flotaryx'))),
        ],
        if (_busy) const Center(child: CircularProgressIndicator()),
        if (_error != null) Text(GarageUiText.get(_error!),
          key: const Key('booking_search_error')),
        if (_showSearchFields && _searched && _shops.isNotEmpty) ...[
          Text(GarageUiText.get('bookingSearchLimitHint'),
            key: const Key('booking_search_limit_hint')),
          const SizedBox(height: 12),
          KeyedSubtree(key: ValueKey('country_$_generation'),
          child: DropdownButtonFormField<String>(key: const Key('booking_search_country'),
            initialValue: _countryFilter, isExpanded: true,
            decoration: InputDecoration(labelText: tr('country'),
              border: const OutlineInputBorder()),
            items: [
              DropdownMenuItem(value: '', child: Text(
                GarageUiText.get('bookingSearchAllCountries'), overflow: TextOverflow.ellipsis)),
              for (final country in _countries)
                DropdownMenuItem(value: country, child: Text(
                  '${fleetCountryName(country, locale: AppLocale.language.value)} ($country)',
                  overflow: TextOverflow.ellipsis)),
            ],
            onChanged: _busy ? null : (value) => setState(() => _countryFilter = value ?? ''),
          )),
          if (_visibleShops.isEmpty)
            Text(GarageUiText.get(_countryFilter.isEmpty
                ? 'bookingSearchNoService' : 'bookingSearchNoFilters'),
              key: Key(_countryFilter.isEmpty
                ? 'booking_search_no_service' : 'booking_search_no_filters'))
          else
            Text(GarageUiText.format('bookingSearchCount', {'count': _visibleShops.length}),
              key: const Key('booking_search_count')),
        ],
        for (final shop in _visibleShops) Card(
          key: Key('booking_shop_${shop.workspaceId}'),
          shape: shop.workspaceId == widget.initialWorkshopId
            ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: Theme.of(context).colorScheme.primary, width: 2)) : null,
          child: Padding(padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(shop.name, style: Theme.of(context).textTheme.titleMedium),
                Text('${shop.city}, ${shop.country}'),
                if (shop.address != null && shop.postcode != null)
                  Text('${shop.address}, ${shop.postcode}'),
                if (shop.distanceMiles == 0)
                  Text(authText('Same postcode district', 'Ten sam rejon pocztowy'))
                else if (shop.distanceMiles != null)
                  Text(authText(
                    'Approx. ${shop.distanceMiles} mi',
                    'Około ${shop.distanceMiles} mil',
                  )),
                Text(shop.services.map((service) => bookingServiceLabel(service)).join(', ')),
                Text(GarageUiText.format('bookingWorkshopZone', {'zone': shop.timeZone})),
                OutlinedButton(key: Key('booking_open_${shop.workspaceId}'),
                  onPressed: _busy || _opening || _resolving || _recoveryBlocked
                    ? null : () => _open(shop),
                  child: Text(GarageUiText.get('bookingRequestTime'))),
                if (workshopDirections(
                    address: shop.address, postcode: shop.postcode, city: shop.city)
                    case final directions?)
                  TextButton.icon(
                    key: Key('booking_directions_${shop.workspaceId}'),
                    onPressed: () => _openMaps(directions),
                    icon: const Icon(Icons.directions_outlined),
                    label: Text(authText('Get directions', 'Wyznacz trasę')),
                  ),
              ]),
          ),
        ),
      ]),
    ),
    );
  }
}

/// Calendar/time picker interprets the selection in the user's device zone,
/// NEVER claims the workshop's available calendar slots.
Future<DateTime?> pickBookingTime(BuildContext context) async {
  final now = DateTime.now();
  final first = now.add(const Duration(hours: 2));
  final day = await showDatePicker(context: context,
    firstDate: first,
    lastDate: now.add(const Duration(days: 90)),
    initialDate: first.add(const Duration(days: 1)));
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(context: context,
    initialTime: const TimeOfDay(hour: 10, minute: 0));
  if (time == null || !context.mounted) return null;
  final selected = bookingLocalStart(year: day.year, month: day.month,
      day: day.day, hour: time.hour, minute: time.minute);
  if (selected == null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      GarageUiText.get('bookingInvalidLocalTime'))));
  }
  return selected;
}

class GarageBookingRequestScreen extends StatefulWidget {
  const GarageBookingRequestScreen({
    required this.shop, required this.submit,
    this.pickTime = pickBookingTime, this.canViewBookings = false, super.key,
    this.canRecover = false,
  });
  final GarageBookingWorkshop shop;
  final BookingSubmit submit;
  final BookingTimePicker pickTime;
  final bool canViewBookings;
  final bool canRecover;

  @override
  State<GarageBookingRequestScreen> createState() => _GarageBookingRequestState();
}

class _GarageBookingRequestState extends State<GarageBookingRequestScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _make = TextEditingController();
  final _model = TextEditingController();
  final _registration = TextEditingController();
  final _concern = TextEditingController();
  String? _service;
  DateTime? _when;
  bool _busy = false;
  String? _error;
  bool _sent = false;
  bool _uncertain = false;
  bool _picking = false;
  bool _leaving = false;
  int _generation = 0;
  String _requestKey = newBookingRequestKey();
  int _serviceVersion = 0;

  @override
  void didUpdateWidget(covariant GarageBookingRequestScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shop.workspaceId != widget.shop.workspaceId ||
        oldWidget.submit != widget.submit ||
        oldWidget.pickTime != widget.pickTime) {
      // Never reuse private customer details, service selection, or
      // submission outcome for a different workshop/account scope.
      _generation++;
      _serviceVersion++;
      _busy = false;
      _sent = false;
      _uncertain = false;
      _picking = false;
      _leaving = false;
      _requestKey = newBookingRequestKey();
      _error = null;
      _service = null;
      _when = null;
      for (final controller in
          [_name, _make, _model, _registration, _concern]) {
        controller.clear();
      }
    } else if (!listEquals(oldWidget.shop.services, widget.shop.services) ||
        oldWidget.shop.timeZone != widget.shop.timeZone) {
      _serviceVersion++;
      _service = null;
      _when = null;
      // Profile changes must never turn an in-flight, sent or uncertain
      // request into a new submission. Keep its key and outcome guard.
      if (!_busy && !_sent && !_uncertain) {
        _generation++;
        _picking = false;
        _error = null;
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    for (final c in [_name, _make, _model, _registration, _concern]) {
      c.dispose();
    }
    super.dispose();
  }

  Widget _field(String key, String label, TextEditingController controller,
      {int limit = 120, int min = 2, bool optional = false, int lines = 1}) =>
    TextFormField(key: Key(key), controller: controller,
      enabled: !_busy && !_uncertain,
      maxLength: limit, maxLines: lines,
      decoration: InputDecoration(labelText: label,
        border: const OutlineInputBorder()),
      validator: (value) {
        final n = value?.trim().length ?? 0;
        return (optional && n == 0) || (n >= min && n <= limit)
          ? null : GarageUiText.get('bookingInvalidField');
      });

  Future<void> _pick() async {
    if (!mounted || _busy || _picking || _sent || _uncertain) return;
    final gen = _generation;
    final pickTime = widget.pickTime;
    // A rejected or cancelled replacement must not leave a previous time
    // ready to submit as though the new selection had succeeded.
    setState(() { _picking = true; _when = null; _error = null; });
    try {
      final when = await pickTime(context);
      if (when != null && mounted && gen == _generation) {
        setState(() { _when = when; _error = null; });
      }
    } catch (_) {
      if (mounted && gen == _generation) {
        setState(() => _error = 'bookingInvalidLocalTime');
      }
    } finally {
      if (mounted && gen == _generation) setState(() => _picking = false);
    }
  }

  Future<void> _send() async {
    if (_busy || _picking || _sent || _uncertain ||
        !(_form.currentState?.validate() ?? false)) return;
    final when = _when;
    if (when == null ||
        when.isBefore(DateTime.now().add(const Duration(hours: 1))) ||
        when.isAfter(DateTime.now().add(const Duration(days: 90)))) {
      setState(() => _error = 'bookingChooseWithin90Days');
      return;
    }
    final gen = ++_generation;
    final submit = widget.submit;
    final workspaceId = widget.shop.workspaceId;
    setState(() { _busy = true; _error = null; });
    try {
      await submit(
        workspaceId: workspaceId,
        requestKey: _requestKey,
        customerName: _name.text.trim(),
        vehicleMake: _make.text.trim(),
        vehicleModel: _model.text.trim(),
        registration: _registration.text.trim().isEmpty
            ? null : _registration.text.trim(),
        service: _service!,
        concern: _concern.text.trim(),
        desiredStart: when,
      );
      if (mounted && gen == _generation) setState(() => _sent = true);
    } on BookingRecoveryUnavailable {
      // Persistence failed before POST, so the user may retry saving locally.
      if (mounted && gen == _generation) {
        setState(() => _error = 'bookingRecoveryStorage');
      }
    } catch (_) {
      // A timeout can happen after the server accepted a request.
      // Keep the same key and fail closed; recovery must check current status.
      // A replay can identify a terminal booking, not a newly reserved slot.
      if (mounted && gen == _generation) {
        setState(() {
          _uncertain = true;
          _error = 'bookingRequestUncertain';
        });
      }
    } finally {
      if (mounted && gen == _generation) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final serviceVersion = _serviceVersion;
    final requestGeneration = _generation;
    return Scaffold(
    appBar: AppBar(title: Text(widget.shop.name)),
    body: SafeArea(child: ListView(
      padding: const EdgeInsets.all(16),
      children: _sent ? [
        const Icon(Icons.mark_email_read_outlined, size: 48),
        Text(GarageUiText.get('bookingRequestSent'),
          key: const Key('booking_sent_notice')),
        if (widget.canViewBookings) _viewBookingsButton(),
        OutlinedButton(key: const Key('booking_done'),
          onPressed: _leaving ? null : () => _leave(null, requestGeneration),
          child: Text(GarageUiText.get('bookingDone'))),
      ] : [
        Text(GarageUiText.get('bookingRequestDisclaimer'),
          key: const Key('booking_request_disclaimer')),
        const SizedBox(height: 8),
        Text(GarageUiText.format('bookingDeviceZoneHint', {
          'deviceZone': (_when ?? DateTime.now()).toLocal().timeZoneName,
          'workshopZone': widget.shop.timeZone,
        }),
          key: const Key('booking_time_zone_hint')),
        const SizedBox(height: 16),
        Form(key: _form, child: Column(children: [
          _field('booking_name', GarageUiText.get('bookingCustomerName'), _name),
          _field('booking_make', GarageUiText.get('bookingVehicleMake'), _make, limit: 80, min: 1),
          _field('booking_model', GarageUiText.get('bookingVehicleModel'), _model, limit: 80, min: 1),
          _field('booking_registration', GarageUiText.get('bookingRegistration'),
              _registration, limit: 30, min: 1, optional: true),
          KeyedSubtree(key: ValueKey(serviceVersion), child: DropdownButtonFormField<String>(
            key: const Key('booking_service'),
            value: _service,
            isExpanded: true,
            itemHeight: null,
            selectedItemBuilder: (context) => widget.shop.services.map((service) =>
              Align(alignment: AlignmentDirectional.centerStart,
                child: Text(bookingServiceLabel(service), maxLines: 1,
                  overflow: TextOverflow.ellipsis))).toList(),
            decoration: InputDecoration(border: const OutlineInputBorder(),
              labelText: GarageUiText.get('bookingService')),
            items: widget.shop.services.map((service) =>
              DropdownMenuItem(value: service, child: Text(bookingServiceLabel(service),
                maxLines: 2, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: _busy || _uncertain ? null : (value) {
              if (mounted && !_busy && !_uncertain && serviceVersion == _serviceVersion &&
                  (value == null || widget.shop.services.contains(value))) {
                setState(() => _service = value);
              }
            },
            validator: (value) => value == null
                ? GarageUiText.get('bookingChooseService') : null,
          )),
          const SizedBox(height: 10),
          _field('booking_concern', GarageUiText.get('bookingConcern'),
              _concern, limit: 1000, min: 3, lines: 3),
        ])),
        OutlinedButton(
          key: const Key('booking_pick_time'),
          onPressed: _busy || _picking || _uncertain ? null : _pick,
          child: Text(_when == null
            ? GarageUiText.get('bookingPickTime')
            : bookingLocalTimeLabel(_when!))),
        if (_error != null) Text(GarageUiText.get(_error!), key: const Key('booking_request_error')),
        if (_uncertain && widget.canViewBookings) _viewBookingsButton(),
        if (_uncertain && widget.canRecover) OutlinedButton(
          key: const Key('booking_recovery_back'),
          onPressed: _leaving ? null : () => _leave(null, requestGeneration),
          child: Text(GarageUiText.get('bookingRecoveryCheck'))),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (_service != null && _when != null)
            BookingRequestReview(service: _service!, when: _when!,
              workshopZone: widget.shop.timeZone),
          FilledButton(key: const Key('booking_send'),
            onPressed: _busy || _picking || _uncertain ? null : _send,
            child: Text(GarageUiText.get(_busy ? 'bookingSending' : 'bookingSubmitRequest'))),
        ]),
      ],
    )),
  );
  }

  Widget _viewBookingsButton() {
    final generation = _generation;
    return OutlinedButton(key: const Key('booking_view_bookings'),
      onPressed: _leaving ? null : () => _leave(BookingRequestExit.bookings, generation),
      child: Text(GarageUiText.get('myBookings')));
  }

  void _leave(BookingRequestExit? result, int generation) {
    if (!mounted || _leaving || generation != _generation || (!_sent && !_uncertain) ||
        (result == BookingRequestExit.bookings && !widget.canViewBookings)) return;
    setState(() => _leaving = true);
    Navigator.of(context).pop(result);
  }
}
