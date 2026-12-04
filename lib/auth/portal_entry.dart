import 'package:flutter/material.dart';
import '../garage/garage_ui_text.dart';

enum PortalEntry {
  fleet(Icons.local_shipping_outlined),
  garage(Icons.build_outlined),
  customer(Icons.calendar_month_outlined);

  const PortalEntry(this.icon);

  final IconData icon;

  String get label => switch (this) {
    PortalEntry.fleet => 'Flotaryx Fleet',
    PortalEntry.garage => 'Flotaryx Garage',
    PortalEntry.customer => GarageUiText.get('myBookings'),
  };
}

PortalEntry? portalEntryFromUri(Uri uri) => switch (uri.queryParameters['portal']) {
  'fleet' => PortalEntry.fleet,
  'garage' => PortalEntry.garage,
  'customer' || 'search' => PortalEntry.customer,
  _ => null,
};

bool isGarageCheckoutReturn(Uri uri) =>
    portalEntryFromUri(uri) == PortalEntry.garage &&
    uri.queryParameters['garage_billing'] == 'success';

/// Navigation intent only. Memberships and server permissions grant access.
class PortalEntryPicker extends StatelessWidget {
  const PortalEntryPicker({required this.selected, required this.onSelected,
    this.onFindWorkshop, super.key});
  final PortalEntry? selected;
  final ValueChanged<PortalEntry>? onSelected;
  final VoidCallback? onFindWorkshop;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const accent = Color(0xFF143D60);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (selected == null) ...[
          Text(GarageUiText.get('chooseModule'), style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
        ],
        for (final entry in PortalEntry.values) ...[
          Semantics(
            key: Key('portal_${entry.name}'),
            selected: selected == entry,
            child: Material(
              color: selected == entry ? const Color(0xFFE8F5F4) : colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(
                  color: selected == entry ? accent : colors.outlineVariant,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onSelected == null ? null : () => onSelected!(entry),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(
                      children: [
                        Icon(entry.icon, size: 20, color: accent),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(entry.label, style: theme.textTheme.titleSmall),
                        ),
                        Icon(
                          selected == entry
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          size: 18,
                          color: selected == entry ? accent : colors.outline,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
        ],
        if (onFindWorkshop != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('portal_find_workshop'),
              onPressed: onFindWorkshop,
              icon: const Icon(Icons.search),
              label: Text(GarageUiText.get('findWorkshop')),
            ),
          ),
      ],
    );
  }
}
