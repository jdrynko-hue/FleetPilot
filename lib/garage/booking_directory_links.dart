final _workspaceId = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
  r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

bool isPilotWorkshopPostcode(String postcode) =>
    RegExp(r'^LU[1-7][0-9][A-Z]{2}$')
        .hasMatch(postcode.replaceAll(RegExp(r'\s+'), '').toUpperCase());

String? bookingWorkshopFromUri(Uri uri) {
  if (uri.queryParameters['portal'] != 'search') return null;
  final id = uri.queryParameters['workshop'];
  return id != null && _workspaceId.hasMatch(id) ? id : null;
}

Uri? workshopBookingLink(Uri base, String workspaceId) {
  final production = base.host == 'flotaryx.com' && base.path == '/app/';
  final preview = base.host.endsWith('.chatgpt.site') &&
      const {'/app/', '/booking-recovery-qa/'}.contains(base.path);
  if (base.scheme != 'https' || (!production && !preview) ||
      base.port != 443 || base.userInfo.isNotEmpty || base.hasQuery || base.hasFragment ||
      !_workspaceId.hasMatch(workspaceId)) {
    return null;
  }
  return base.replace(queryParameters: {'portal': 'search', 'workshop': workspaceId});
}

Uri? workshopDirections({String? address, String? postcode, required String city}) {
  if (address == null || postcode == null) return null;
  return Uri.https('www.google.com', '/maps/dir/', {
    'api': '1',
    'destination': '$address, $city, $postcode, UK',
    'travelmode': 'driving',
  });
}

Uri? workshopMapSearch({required String location, required String country,
    String category = 'car repair'}) {
  final place = location.trim();
  final market = country.trim();
  if (place.length < 2 || place.length > 80 ||
      market.length < 2 || market.length > 80) {
    return null;
  }
  return Uri.https('www.google.com', '/maps/search/', {
    'api': '1',
    'query': '$category, $place, $market',
  });
}
