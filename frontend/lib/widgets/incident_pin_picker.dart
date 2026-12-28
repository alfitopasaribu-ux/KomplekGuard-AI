import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../core/constants/app_constants.dart';
import '../core/theme/nexus_guard_theme.dart';

class IncidentPinPicker extends StatefulWidget {
  final LatLng? point;
  final double? radius;

  const IncidentPinPicker({super.key, this.point, this.radius});

  @override
  State<IncidentPinPicker> createState() => _IncidentPinPickerState();
}

class _IncidentPinPickerState extends State<IncidentPinPicker> {
  final _tiles = NetworkTileProvider();
  final _map = MapController();
  late LatLng? _selected = widget.point;
  bool _tileError = false;

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  void _tileFailed() {
    if (_tileError || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_tileError) setState(() => _tileError = true);
    });
  }

  void _restore() {
    final p = widget.point;
    if (p == null) return;
    setState(() => _selected = p);
    _map.move(p, 18);
  }

  @override
  Widget build(BuildContext context) {
    final point = _selected;
    final start = widget.point;
    final radius = widget.radius;
    final original = start != null && start == point;
    final zoom = start == null
        ? 14.0
        : radius == null || radius <= 40
        ? 18.0
        : radius <= 150
        ? 16.0
        : 14.0;
    return Scaffold(
      appBar: AppBar(title: const Text('Periksa titik kejadian')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  FlutterMap(
                    key: const Key('incident-picker-map'),
                    mapController: _map,
                    options: MapOptions(
                      // The default is a viewport only. It is never a picked location.
                      initialCenter:
                          start ??
                          const LatLng(
                            AppConstants.defaultLat,
                            AppConstants.defaultLng,
                          ),
                      initialZoom: zoom,
                      minZoom: 3,
                      maxZoom: 19,
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                      ),
                      onTap: (_, p) {
                        if (p.longitude.abs() <= 180 &&
                            p.latitude.abs() <= 90) {
                          setState(() => _selected = p);
                        }
                      },
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'com.komplekguard.ai',
                        maxNativeZoom: 19,
                        tileProvider: _tiles,
                        errorTileCallback: (_, __, ___) => _tileFailed(),
                      ),
                      if (original &&
                          radius != null &&
                          radius > 0 &&
                          radius <= 1000)
                        CircleLayer(
                          circles: [
                            CircleMarker(
                              point: start,
                              radius: radius,
                              useRadiusInMeter: true,
                              color: const Color(0x28107768),
                              borderStrokeWidth: 1.5,
                              borderColor: NexusGuard.emerald,
                            ),
                          ],
                        ),
                      if (point != null)
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: point,
                              width: 50,
                              height: 50,
                              alignment: const Alignment(0, -0.8),
                              child: const IgnorePointer(
                                child: Icon(
                                  Icons.location_on,
                                  color: Color(0xffbf373b),
                                  size: 48,
                                  shadows: [
                                    Shadow(color: Colors.white, blurRadius: 6),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                  Positioned(
                    right: 10,
                    top: 10,
                    child: Material(
                      elevation: 2,
                      borderRadius: BorderRadius.circular(12),
                      color: Colors.white,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final step in [1, -1])
                            IconButton(
                              tooltip: step > 0 ? 'Perbesar' : 'Perkecil',
                              icon: Icon(step > 0 ? Icons.add : Icons.remove),
                              onPressed: () => _map.move(
                                _map.camera.center,
                                (_map.camera.zoom + step)
                                    .clamp(3.0, 19.0)
                                    .toDouble(),
                              ),
                            ),
                          if (start != null)
                            IconButton(
                              tooltip: 'Kembali ke titik awal',
                              icon: const Icon(Icons.undo),
                              onPressed: _restore,
                            ),
                        ],
                      ),
                    ),
                  ),
                  const Positioned(
                    bottom: 0,
                    right: 0,
                    child: ColoredBox(
                      color: Colors.white,
                      child: Padding(
                        padding: EdgeInsets.all(3),
                        child: Text(
                          '© OpenStreetMap contributors',
                          style: TextStyle(
                            fontSize: 11,
                            color: NexusGuard.slate,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .43,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      point == null
                          ? 'Ketuk lokasi kejadian untuk memasang pin.'
                          : 'Ketuk peta untuk memindahkan pin ke lokasi kejadian.',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (point != null)
                      Text(
                        '${point.latitude.toStringAsFixed(7)}, ${point.longitude.toStringAsFixed(7)}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    if (original && radius != null)
                      Text('Estimasi akurasi perangkat ±${radius.ceil()} m.'),
                    if (_tileError)
                      const Text(
                        'Sebagian peta gagal dimuat. Jika lokasinya tidak jelas, kembali dan isi patokan.',
                        style: TextStyle(color: Color(0xff994708)),
                      ),
                    const SizedBox(height: 10),
                    FilledButton(
                      key: const Key('incident-use-point'),
                      style: FilledButton.styleFrom(
                        backgroundColor: NexusGuard.emerald,
                        minimumSize: const Size(0, 48),
                      ),
                      onPressed: point == null
                          ? null
                          : () => Navigator.pop(context, point),
                      child: const Text('Gunakan titik ini'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
