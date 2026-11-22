import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import '../domain/picked_location.dart';
import 'location_picker_screen.dart';

/// Form field used in "New appointment" / "Edit job" for pickup and destination.
/// Valid only when BOTH the free-text address and the map pin are present.
class LocationField extends FormField<PickedLocation> {
  LocationField({
    super.key,
    required String label,
    super.initialValue,
    super.onSaved,
    LatLng? Function()? otherEnd,
    ValueChanged<PickedLocation>? onChanged,
  }) : super(
          validator: (v) => locationFieldError(v),
          builder: (state) {
            final v = state.value;
            return InputDecorator(
              decoration: InputDecoration(labelText: label, errorText: state.errorText, border: const OutlineInputBorder()),
              child: Row(children: [
                Icon(v == null ? Icons.location_off_outlined : Icons.location_on, color: v == null ? Colors.grey : Colors.red),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    v == null ? 'Not set' : '${v.addressText}${v.landmark?.isNotEmpty == true ? ' — ${v.landmark}' : ''}\n${v.lat.toStringAsFixed(5)}, ${v.lng.toStringAsFixed(5)}',
                    maxLines: 3,
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.map_outlined),
                  label: Text(v == null ? 'Choose on map' : 'Change'),
                  onPressed: () async {
                    final picked = await Navigator.of(state.context).push<PickedLocation>(MaterialPageRoute(
                      builder: (_) => LocationPickerScreen(title: label, initial: v, referencePoint: otherEnd?.call()),
                    ));
                    if (picked != null) {
                      state.didChange(picked);
                      onChanged?.call(picked);
                    }
                  },
                ),
              ]),
            );
          },
        );
}

String? locationFieldError(PickedLocation? v) {
  if (v == null) return 'Choose the location on the map';
  if (v.addressText.trim().length < 3) return 'Write the address / landmark';
  return null;
}
