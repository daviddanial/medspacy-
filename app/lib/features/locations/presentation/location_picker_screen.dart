import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../../core/backend/providers.dart';
import '../../../core/geo/geo.dart';
import '../../../core/geo/map_link.dart';
import '../../../core/widgets/friendly_error.dart';
import '../domain/picked_location.dart';

/// Fix 01 — dispatcher chooses pickup / destination ON THE MAP, plus free text.
/// UX: the pin is fixed in the centre of the screen; the user moves the map under it (works
/// one-handed and precisely on small phones). Three ways to place it: pan the map, search an
/// address, or "use my location". Confirm is blocked until the pin was actually placed.
///
/// Fix 15: placing the pin fills the Address box by itself (server → OpenStreetMap), about a second
/// after the map stops. It never overwrites what the user typed. Where no address is known (or the
/// lookup fails) the pin's position is used ("Pin 8.99570, 38.78960"), so a pin alone is enough.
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
  bool _locating = false, _searching = false;
  String? _error;
  String? _found; // Fix 08: what the search box understood, e.g. "From a Google Maps / Telegram link"
  // Fix 15: address from the pin
  Timer? _reverseTimer;
  int _reverseSeq = 0;
  late bool _autoAddress = (widget.initial?.addressText ?? '').trim().isEmpty; // the box may be filled from the pin
  bool _lookingUp = false;
  String? _addressNote;

  @override
  void initState() {
    super.initState();
    _source = widget.initial?.source; // an existing pin counts as placed
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _reverseTimer?.cancel();
    _address.dispose();
    _landmark.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Fix 08 — the search box understands, in this order:
  ///  1. a pasted map link / coordinates / plus code → the pin jumps there at once (no server needed);
  ///  2. a short link (maps.app.goo.gl/…) → the server follows it and returns the pin;
  ///  3. anything else → place search (OpenStreetMap through the server).
  void _onSearchChanged(String q, {bool now = false}) {
    _debounce?.cancel();
    setState(() => _found = null);
    final local = parseMapInput(q, near: (lat: _center.latitude, lng: _center.longitude));
    if (local != null) {
      _goTo(LatLng(local.lat, local.lng), PinSource.searchResult);
      setState(() => _found = local.describe());
      return;
    }
    if (q.trim().length < 3) {
      setState(() => _results = const []);
      return;
    }
    _debounce = Timer(Duration(milliseconds: now ? 0 : 600), () async {
      setState(() => _searching = true);
      final geo = ref.read(geoRepositoryProvider);
      try {
        if (looksLikeMapLink(q)) {
          final p = await geo.resolve(q, nearLat: _center.latitude, nearLng: _center.longitude);
          if (!mounted) return;
          _goTo(LatLng(p.lat, p.lng), PinSource.searchResult);
          setState(() => _found = 'From the map link');
        } else {
          final r = await geo.search(q, nearLat: _center.latitude, nearLng: _center.longitude);
          if (mounted) setState(() => _found = r.isEmpty ? 'No place found — try a nearby landmark, or paste a map link' : null);
          if (mounted) setState(() => _results = r);
        }
      } catch (e) {
        if (mounted) setState(() => _found = FriendlyError.messageOf(e));
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text?.trim();
    if (t == null || t.isEmpty) {
      setState(() => _found = 'The clipboard is empty — copy a location in Telegram or Google Maps first');
      return;
    }
    _search.text = t;
    _onSearchChanged(t, now: true);
  }

  void _goTo(LatLng p, PinSource src, {double zoom = 17, double? accuracy, bool lookUp = true}) {
    _map.move(p, zoom);
    setState(() {
      _center = p;
      _source = src;
      _accuracy = accuracy;
      _results = const [];
    });
    if (lookUp) _pinMoved(delay: Duration.zero);
  }

  /// Fix 15 — the pin moved: look its address up once the map is still (or say to check a typed one).
  void _pinMoved({Duration delay = const Duration(milliseconds: 900)}) {
    _reverseTimer?.cancel();
    if (!_autoAddress) {
      if (_address.text.trim().isNotEmpty) setState(() => _addressNote = 'The pin moved — check that the address still matches');
      return;
    }
    _reverseTimer = Timer(delay, _lookUpAddress);
  }

  Future<void> _lookUpAddress() async {
    final p = _center;
    final seq = ++_reverseSeq;
    setState(() => _lookingUp = true);
    String text, note;
    try {
      final r = await ref.read(geoRepositoryProvider).reverse(p.latitude, p.longitude);
      final short = shortAddress(r?.label);
      if (short != null) {
        text = short;
        note = 'Address filled from the pin — you can edit it';
      } else {
        text = pinAddress(p.latitude, p.longitude);
        note = 'No street address is known here — the pin is used. Add a landmark below.';
      }
    } catch (_) {
      text = pinAddress(p.latitude, p.longitude);
      note = 'The address could not be looked up — the pin is used. Add a landmark below.';
    }
    if (!mounted || seq != _reverseSeq) return; // a newer pin position is being looked up
    setState(() {
      _lookingUp = false;
      if (!_autoAddress) return; // the user typed meanwhile
      _address.text = text;
      _addressNote = note;
      _error = null;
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
    // Fix 15: a pin alone is enough — without an address the pin's position is written
    if (_source != null && _address.text.trim().isEmpty) _address.text = pinAddress(_center.latitude, _center.longitude);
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
            key: const Key('map-search'),
            controller: _search,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Place, or paste a map link / coordinates',
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: _searching
                  ? const Padding(padding: EdgeInsets.all(12), child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2)))
                  : IconButton(key: const Key('map-paste'), tooltip: 'Paste a location', icon: const Icon(Icons.content_paste), onPressed: _paste),
            ),
            onChanged: _onSearchChanged,
            onSubmitted: (q) => _onSearchChanged(q, now: true),
          ),
        ),
        if (_found != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(children: [
              Icon(_results.isEmpty && !_found!.startsWith('From') ? Icons.info_outline : Icons.check_circle_outline, size: 16),
              const SizedBox(width: 6),
              Expanded(child: Text(_found!, key: const Key('map-found'), style: Theme.of(context).textTheme.bodySmall)),
            ]),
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
                    _pinMoved(); // Fix 15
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
                            _goTo(LatLng(r.lat, r.lng), PinSource.searchResult, lookUp: false);
                            if (_autoAddress) {
                              // Fix 15: the chosen place names the address (still editable)
                              _address.text = shortAddress(r.label) ?? r.label;
                              setState(() => _addressNote = 'Address filled from the search — you can edit it');
                            }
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
              TextField(
                key: const Key('map-address'),
                controller: _address,
                // Fix 15: typing takes over; clearing the box lets the pin fill it again
                onChanged: (v) => setState(() {
                  _autoAddress = v.trim().isEmpty;
                  _addressNote = null;
                }),
                decoration: InputDecoration(
                  labelText: 'Address (sub-city, woreda, street) *',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: _lookingUp ? const Padding(padding: EdgeInsets.all(12), child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))) : null,
                ),
              ),
              if (_lookingUp || _addressNote != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_lookingUp ? 'Finding the address of the pin…' : _addressNote!, key: const Key('map-address-note'), style: Theme.of(context).textTheme.bodySmall),
                ),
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
