// The report coordinates are authoritative. Street labels never move a pin.
function validPoint(lat, lng) {
  const coordinate = (x, limit) =>
    (typeof x === 'number' || (typeof x === 'string' && /^[+-]?(?:\d+\.?\d*|\.\d+)$/.test(x.trim()))) &&
    Number.isFinite(Number(x)) && Math.abs(Number(x)) <= limit;
  return coordinate(lat, 90) && coordinate(lng, 180);
}

function clean(value, limit) {
  return typeof value === 'string' ? value.replace(/[\s\u0000-\u001f]+/g, ' ').trim().slice(0, limit) : '';
}

function streetLabel(data) {
  const a = data?.address || {};
  // A nearby business or building may be unrelated to the incident.
  const parts = [a.road || a.pedestrian || a.footway || a.path,
    a.village || a.suburb || a.quarter || a.neighbourhood || a.hamlet || a.residential,
    a.city_district || a.district || a.municipality,
    a.city || a.town || a.county, a.state];
  const names = [...new Set(parts.map(p => clean(p, 96)).filter(Boolean))];
  if (!names.length) return null;
  return { address: names.join(', ').slice(0, 320), hasStreet: Boolean(clean(parts[0], 96)) };
}

// Limit upstream work per instance and reuse a recent street lookup. Do not
// send the user's identity, landmark or profile address to the map provider.
const recent = new Map();
let nextLookup = 0;
async function resolveStreet(lat, lng) {
  if (!validPoint(lat, lng)) return null;
  const latitude = Number(lat).toFixed(5);
  const longitude = Number(lng).toFixed(5);
  const key = latitude + ',' + longitude;
  const now = Date.now();
  for (const [id, entry] of recent) if (entry.expires <= now) recent.delete(id);
  if (recent.has(key)) return recent.get(key).value;
  if (now < nextLookup) return null;
  nextLookup = now + 1100;
  try {
    const url = new URL('https://nominatim.openstreetmap.org/reverse');
    url.search = new URLSearchParams({ format: 'jsonv2', lat: latitude, lon: longitude,
      zoom: '17', addressdetails: '1', 'accept-language': 'id' });
    const response = await fetch(url.href, {
      signal: AbortSignal.timeout(3000),
      headers: { 'User-Agent': 'KomplekGuardAI/1.0 (+https://komplekguard-frontend.vercel.app/)',
        Accept: 'application/json' },
    });
    if (!response.ok) return null;
    const value = streetLabel(await response.json());
    if (value) {
      if (recent.size >= 100) recent.delete(recent.keys().next().value);
      recent.set(key, { value, expires: now + 120000 });
    }
    return value;
  } catch {
    return null;
  }
}

async function reportAddress(input, lookup = resolveStreet) {
  const { latitude, longitude } = input;
  const supplied = clean(input.address, 320);
  const landmark = clean(input.landmark, 140);
  const place = supplied || (input.streetReviewed === true ? null : (await lookup(latitude, longitude))?.address);
  const label = place || ('Koordinat: ' + Number(latitude) + ', ' + Number(longitude));
  return landmark ? label + '\nPatokan: ' + landmark : label;
}

// Accuracy is a device estimate. A manually moved point must not inherit it.
function locationMeta(input) {
  const source = input.locationSource;
  if (!['device', 'pin', 'manual'].includes(source)) return {};
  const m = input.locationAccuracyMeters;
  const result = { locationSource: source };
  if (source === 'device' && Number.isFinite(m) && m > 0 && m <= 40075000) {
    result.locationAccuracyMeters = Math.ceil(m);
  }
  return result;
}

module.exports = { validPoint, streetLabel, resolveStreet, reportAddress, locationMeta };
