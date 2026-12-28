import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/services/incident_location.dart';
import 'package:geolocator/geolocator.dart';

void main() {
  final now = DateTime.utc(2026, 1, 1);
  Position fix(double m, {double lat = -8.62, int age = 0}) => Position(
    longitude: 115.2,
    latitude: lat,
    accuracy: m,
    timestamp: now.subtract(Duration(seconds: age)),
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );

  test('stale, malformed and future readings are discarded', () {
    final best = IncidentFix();
    expect(best.consider(fix(1, age: 31), now), false);
    expect(best.consider(fix(1, age: -20), now), false);
    expect(best.consider(fix(1, lat: 91), now), false);
    expect(best.consider(fix(1, lat: double.nan), now), false);
    expect(best.hasPoint, false);
  });

  test('keeps the smallest valid radius and can finish early', () {
    final best = IncidentFix();
    expect(best.consider(fix(0), now), true);
    expect(best.accuracy, isNull);
    expect(best.consider(fix(48), now), true);
    expect(best.consider(fix(78), now), false);
    expect(best.accuracy, 48);
    expect(best.sufficient, false);
    expect(best.consider(fix(6.3), now), true);
    expect(best.accuracy, 6.3);
    expect(best.sufficient, true);
  });

  test('stops after five usable readings even when accuracy is poor', () {
    final best = IncidentFix();
    for (int i = 0; i < 5; i++) {
      best.consider(fix(150.0 + i), now);
    }
    expect(best.accuracy, 150);
    expect(best.sufficient, true);
  });

  test('only precise device views display a reported radius', () {
    const data = {'locationSource': 'device', 'locationAccuracyMeters': 4.9};
    expect(incidentSource(data), contains('±5 m'));
    expect(incidentRadius({...data, 'locationSource': 'pin'}), isNull);
    expect(incidentRadius({...data, 'locationSource': 'manual'}), isNull);
    expect(incidentSource({...data, 'locationApproximate': true}), isNull);
    expect(incidentSource({}), isNull);
  });
}
