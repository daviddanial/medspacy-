import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/backend/providers.dart';
import '../../../core/geo/geo.dart';
import '../domain/picked_location.dart';

/// Fix 01 — dispatcher chooses pickup / destination ON THE MAP, plus free text.
/// UX: the pin is fixed in the centre of the screen; the user moves the map under it (works
/// one-handed and precisely on small phones). Three ways to place it: pan the map, search an
/// address, or "use my location". Confirm is blocked until the pin was actually placed.
class LocationPickerScreen extends ConsumerStatefulWidget {
  const LocationPickerScreen({super.key, required this.title, this.initial, this.referencePoint});

  final String title; // e.g. "Pickup location" (from brand terminology)
  final PickedLocation? initial;
  /// Optional other end of the trip (shows distance, e.g. pickup ↔ destination).
  final LatLng? referencePoint;

  static const addisAbaba = LatLng(9.0107, 38.7613);

  @override
  ConsumerState<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends ConsumerState<LocationPickerScreen> {
  final _map = MapController();
  late final TextEditingController _address = TextEditingController(text: widget.initial?.addressText ?? '');
  late final TextEditingController _landmark = TextEditingController(text: widget.initial?.landmark ?? '');
  final _search = TextEditingController();
  late LatLng _center = widget.initial != null ? LatLng(widget.initial!.lat, widget.initial!.lng) : LocationPickerScreen.addisAbaba;
  PinSource? _source;
  double? _accuracy;
  List<GeoSearchResult> _results = const [];
  Timer? _debounce;
  bool _locating = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _source = widget.initial?.source; // an existing pin counts as placed
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _address.dispose();
    _landmark.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), () async {
      final r = await ref.read(geoRepositoryProvider).search(q, nearLat: _center.latitude, nearLng: _center.longitude);
      if (mounted) setState(() => _results = r);
    });
  }

  void _goTo(LatLng p, PinSource src, {double zoom = 17, double? accuracy}) {
    _map.move(p, zoom);
    setState(() {
      _center = p;
      _source = src;
      _accuracy = accuracy;
      _results = const [];
    });
  }

  Future<void> _useMyLocation() async {
    setState(() => _locating = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) throw Exception('Location permission denied');
      final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 15)));
      _goTo(LatLng(pos.latitude, pos.longitude), PinSource.deviceGps, accuracy: pos.accuracy);
    } catch (e) {
      setState(() => _error = 'Could not get your location. Move the map to place the pin.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _confirm() {
    final problem = pickerProblem(address: _address.text, placed: _source != null, lat: _center.latitude, lng: _center.longitude);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.of(context).pop(PickedLocation(
      addressText: _address.text.trim(), landmark: _landmark.text.trim(),
      lat: _center.latitude, lng: _center.longitude, source: _source!, accuracyM: _accuracy,
      floor: widget.initial?.floor, hasElevator: widget.initial?.hasElevator ?? false,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final ref0 = widget.referencePoint;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: TextField(
            controller: _search,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search a place (optional)', border: OutlineInputBorder(), isDense: true),
            onChanged: _onSearchChanged,
          ),
        ),
        Expanded(
          child: Stack(children: [
            FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: _center,
                initialZoom: widget.initial != null ? 17 : 12,
                onPositionChanged: (camera, hasGesture) {
                  if (hasGesture) {
                    setState(() {
                      _center = camera.center;
                      _source = PinSource.mapPin;
                      _accuracy = null;
                    });
                  }
                },
              ),
              children: [
                TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.example.logistics'),
                if (ref0 != null) MarkerLayer(markers: [Marker(point: ref0, child: const Icon(Icons.flag, color: Colors.black54))]),
              ],
            ),
            // Fixed centre pin (tip of the icon = map centre).
            const IgnorePointer(child: Center(child: Padding(padding: EdgeInsets.only(bottom: 40), child: Icon(Icons.location_on, size: 48, color: Colors.red)))),
            Positioned(
              right: 12, bottom: 12,
              child: FloatingActionButton.small(
                heroTag: 'myloc', onPressed: _locating ? null : _useMyLocation,
                child: _locating ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.my_location),
              ),
            ),
            if (_results.isNotEmpty)
              Positioned(
                left: 12, right: 12, top: 8,
                child: Material(
                  elevation: 4, borderRadius: BorderRadius.circular(8),
                  child: ListView(shrinkWrap: true, children: [
                    for (final r in _results)
                      ListTile(dense: true, leading: const Icon(Icons.place_outlined), title: Text(r.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                          onTap: () {
                            _goTo(LatLng(r.lat, r.lng), PinSource.searchResult);
                            if (_address.text.trim().isEmpty) _address.text = r.label.split(',').take(2).join(',');
                          }),
                  ]),
                ),
              ),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(
                _source == null
                    ? 'Move the map so the red pin is on the exact place'
                    : '${_center.latitude.toStringAsFixed(6)}, ${_center.longitude.toStringAsFixed(6)}'
                        '${_accuracy != null ? ' (±${_accuracy!.round()} m)' : ''}'
                        '${ref0 != null ? ' · ${formatDistance(distanceMeters(_center.latitude, _center.longitude, ref0.latitude, ref0.longitude))} from the other end' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
              TextField(controller: _address, decoration: const InputDecoration(labelText: 'Address (sub-city, woreda, street) *', border: OutlineInputBorder(), isDense: true)),
              const SizedBox(height: 8),
              TextField(controller: _landmark, decoration: const InputDecoration(labelText: 'Landmark / directions (e.g. behind Edna Mall, blue gate)', border: OutlineInputBorder(), isDense: true)),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
              const SizedBox(height: 8),
              FilledButton.icon(onPressed: _confirm, icon: const Icon(Icons.check), label: const Text('Confirm location')),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Pure validation used by the picker (unit-tested).
String? pickerProblem({required String address, required bool placed, required double lat, required double lng}) {
  if (!placed) return 'Place the pin on the map (move the map, search, or use your location).';
  if (address.trim().length < 3) return 'Write the address or a landmark as well.';
  if (!insideServiceCountry(lat, lng)) return 'The pin is outside the service area. Check the map.';
  return null;
}
