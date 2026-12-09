import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Fix 10 — ONE place for the map tiles. Default: OpenStreetMap's public tiles (fine for light use).
/// For a fleet, point it at a tile provider or your own tile server:
///   flutter build … --dart-define=MAP_TILE_URL=https://tiles.example.et/{z}/{x}/{y}.png
final mapTileUrlProvider = Provider<String>((_) => const String.fromEnvironment('MAP_TILE_URL', defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png'));

/// null = flutter_map's network tiles. Tests override it with blank tiles (no network).
final mapTileProviderProvider = Provider<TileProvider?>((_) => null);

TileLayer appTileLayer(WidgetRef ref) => TileLayer(
      urlTemplate: ref.watch(mapTileUrlProvider),
      userAgentPackageName: 'com.example.moving_ops',
      tileProvider: ref.watch(mapTileProviderProvider) ?? NetworkTileProvider(),
    );
