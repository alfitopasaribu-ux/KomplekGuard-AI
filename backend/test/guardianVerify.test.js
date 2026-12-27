const test = require('node:test');
const assert = require('node:assert/strict');
const {
  verificationFor, parseVerification, residentAlertView,
  reviewIndicators, isSensitiveAlert,
} = require('../src/utils/guardianVerify');

const sample = {
  id: 'a1', userId: 'reporter', title: 'Tolong saya di rumah kosong',
  description: 'Saya butuh pertolongan, lokasi rumah kosong',
  latitude: -8.654321, longitude: 115.234567,
  address: 'Alamat tepat dan nomor rumah', photoUrl: 'data:image/png;base64,AA',
  aiSummary: 'Informasi pribadi', category: { name: 'Keamanan' },
  user: { id: 'reporter', name: 'Nama Lengkap', email: 'private@example.test', phone: '123', address: 'Rumah' },
  responses: [{ id: 'r', userId: 'helper', responseStatus: 'MEMBANTU',
    createdAt: new Date(), note: 'Informasi', user: { id: 'helper', name: 'Penolong', phone: '123', role: 'WARGA' } }],
  aiSummaries: [{ summary: 'Rahasia', rawAiResponse: 'rahasia' }],
};

test('cold start defaults to unverified', () => {
  assert.equal(verificationFor('new', new Map()).status, 'BELUM_DIVERIFIKASI');
  assert.equal(parseVerification('not json'), 'BELUM_DIVERIFIKASI');
  assert.equal(parseVerification(JSON.stringify({ status: 'PENJAHAT' })), 'BELUM_DIVERIFIKASI');
});

test('sensitive first report hides exact location, PII, photos and description', () => {
  const data = residentAlertView(sample, { id: 'other', role: 'WARGA' },
    { status: 'BELUM_DIVERIFIKASI' });
  assert.equal(data.locationApproximate, true);
  assert.equal(data.latitude, -8.65);
  assert.equal(data.longitude, 115.23);
  assert.equal(data.address.includes('nomor rumah'), false);
  assert.equal(data.user.phone, undefined);
  assert.equal(data.user.email, undefined);
  assert.equal(data.photoUrl, null);
  assert.equal(data.description.includes('rumah kosong'), false);
  assert.equal(data.aiSummaries[0], undefined);
  assert.equal(data.responses[0].user.phone, undefined);
});

test('original reporter sees own incident without exposing it to everyone', () => {
  const data = residentAlertView(sample, { id: 'reporter', role: 'WARGA' },
    { status: 'BELUM_DIVERIFIKASI' });
  assert.equal(data.locationApproximate, false);
  assert.equal(data.latitude, sample.latitude);
});

test('even verified sensitive reports hide details from the public', () => {
  const data = residentAlertView(sample, { id: 'other', role: 'WARGA' },
    { status: 'TERVERIFIKASI' });
  assert.equal(data.locationApproximate, true);
});

test('ordinary unverified incident has approximate location but readable summary', () => {
  const alert = { ...sample, title: 'Pohon tumbang dekat jalan',
    description: 'Pohon tumbang menutup jalan besar.', photoUrl: null };
  const data = residentAlertView(alert, { id: 'other', role: 'WARGA' },
    { status: 'BELUM_DIVERIFIKASI' });
  assert.equal(isSensitiveAlert(alert), false);
  assert.equal(data.locationApproximate, true);
  assert.equal(data.description, alert.description);
  assert.ok(reviewIndicators(alert).some(x => x.includes('foto')));
});

const { residentViews, sharingLog } = require('../src/utils/incidentSharing');
const incident = { ...sample, status: 'AKTIF', isPublic: true, isFalseAlarm: false, neighborhoodId: null };
const viewer = { id: 'neighbour', role: 'WARGA' };
const share = { shareLocation: true, shareProfile: true, shareEvidence: true };
const grants = [sharingLog(incident, share), sharingLog(incident.responses[0], share, true)];

function mock(logs, options = {}) {
  return {
    neighborhood: { count: async () => options.count || 0 },
    activityLog: { findMany: async ({ where }) => logs.filter(r => where.action.in.includes(r.action)) },
    user: { findMany: async ({ where }) =>
      where.id.in.filter(id => id !== options.inactive).map(id => ({
        id, neighborhoodId: options.areas?.[id] ?? null, name: id, email: id + '@example.test',
        image: 'data:image/png;base64,AA', address: id + ' address', role: 'WARGA',
        phone: id + ' phone', passwordHash: 'secret', latitude: 2, longitude: 3,
      })) },
  };
}

test('signed-in neighbors see opted-in points on map and both contacts on detail only', async () => {
  const [detail] = await residentViews(mock(grants), [incident], viewer, true);
  assert.equal(detail.address, incident.address);
  assert.equal(detail.longitude, incident.longitude);
  assert.equal(detail.locationApproximate, false);
  assert.equal(detail.verificationStatus, 'BELUM_DIVERIFIKASI');
  assert.equal(detail.user.phone, 'reporter phone');
  assert.equal(detail.responses[0].user.email, 'helper@example.test');
  assert.equal(detail.responses[0].note, null);
  assert.equal(detail.user.passwordHash, undefined);
  assert.equal(detail.user.latitude, undefined);
  assert.equal(detail.photoUrl, incident.photoUrl);
  const [map] = await residentViews(mock(grants), [incident], viewer);
  assert.equal(map.latitude, incident.latitude);
  assert.equal(map.user.email, undefined);
  assert.equal(map.responses[0].user.phone, undefined);
});

test('permission to share one field never grants the others, and helpers decide for themselves', async () => {
  const [point] = await residentViews(mock([sharingLog(incident, { shareLocation: true })]), [incident], viewer, true);
  assert.equal(point.locationApproximate, false);
  assert.equal(point.user.email, undefined);
  assert.equal(point.photoUrl, null);
  const [owner] = await residentViews(mock([grants[0]]), [incident], { id: incident.userId }, true);
  assert.equal(owner.responses[0].user.phone, undefined);
  const [other] = await residentViews(mock([grants[1]]), [incident], viewer, true);
  assert.equal(other.user.email, undefined);
  assert.equal(other.locationApproximate, true);
  assert.equal(other.responses[0].user.address, 'helper address');
  assert.equal(JSON.stringify(grants).includes('@example'), false);
});

test('closed, rejected, private, migrated, inactive, wrong author and other neighborhoods stay protected', async () => {
  const reject = { action: 'GUARDIAN_VERIFY:a1', description: '{"status":"DITOLAK"}' };
  for (const [db, changes] of [
    [mock(grants), { status: 'SELESAI' }], [mock(grants), { status: 'DIBATALKAN' }],
    [mock([...grants, reject]), {}], [mock(grants), { isPublic: false }],
    [mock(grants), { isFalseAlarm: true }], [mock(grants, { count: 1 }), {}],
    [mock(grants, { inactive: viewer.id }), {}],
    [mock(grants, { areas: { [viewer.id]: 'west', reporter: 'east', helper: 'east' } }), { neighborhoodId: 'east' }],
    [mock(grants.map(g => ({ ...g, userId: viewer.id }))), {}], [mock([]), {}],
    [mock([sharingLog(incident, { shareLocation: 'true', shareProfile: 1 })]), {}],
  ]) {
    const [view] = await residentViews(db, [{ ...incident, ...changes }], viewer, true);
    assert.equal(view.user.phone, undefined);
    assert.equal(view.responses[0].user.email, undefined);
    assert.equal(view.locationApproximate, true);
    assert.equal(view.photoUrl, null);
  }
});

test('a reply opt-in cannot be reused for another response, even by the same person', async () => {
  const [view] = await residentViews(mock(grants), [{ ...incident, responses: [
    ...incident.responses, { ...incident.responses[0], id: 'second' }] }], viewer, true);
  assert.equal(view.responses[0].user.sharedProfile, true);
  assert.equal(view.responses[1].user.phone, undefined);
});
