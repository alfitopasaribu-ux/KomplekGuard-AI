// ignore_for_file: curly_braces_in_flow_control_structures

import 'package:geolocator/geolocator.dart';

/// Keep a short, bounded sample for a stationary reporter. A manually selected
/// point is independent of these readings.
class IncidentFix {
  Position? _point;
  int _samples = 0;
  double? get accuracy {
    final m = _point?.accuracy;
    return m != null && m.isFinite && m > 0 && m <= 40075000 ? m : null;
  }

  bool get sufficient => (accuracy ?? double.infinity) <= 8 || _samples >= 5;
  bool get hasPoint => _point != null;

  bool consider(Position p, DateTime now) {
    final age = now.difference(p.timestamp);
    if (age > const Duration(seconds: 30) ||
        age < const Duration(seconds: -2) ||
        !p.latitude.isFinite ||
        !p.longitude.isFinite ||
        p.latitude.abs() > 90 ||
        p.longitude.abs() > 180)
      return false;
    _samples++;
    if (_point != null &&
        (!p.accuracy.isFinite ||
            p.accuracy <= 0 ||
            p.accuracy > 40075000 ||
            (accuracy != null && p.accuracy >= accuracy!)))
      return false;
    _point = p;
    return true;
  }
}

double? incidentRadius(Map data) {
  final meters = data['locationAccuracyMeters'];
  if (data['locationApproximate'] == true ||
      data['locationSource'] != 'device' ||
      meters is! num ||
      !meters.isFinite ||
      meters <= 0 ||
      meters > 40075000)
    return null;
  return meters.toDouble();
}

String? incidentSource(Map data) {
  if (data['locationApproximate'] == true) return null;
  switch (data['locationSource']) {
    case 'device':
      final meters = incidentRadius(data);
      return meters == null
          ? 'Lokasi perangkat • akurasi tidak tersedia'
          : 'Lokasi perangkat • estimasi akurasi ±${meters.ceil()} m';
    case 'pin':
      return 'Pin dipilih oleh pelapor';
    case 'manual':
      return 'Koordinat diisi oleh pelapor';
    default:
      return null;
  }
}
