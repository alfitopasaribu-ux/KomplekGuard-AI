const { withAssessment } = require('./incidentAssessment');
const { locationMeta } = require('./incidentLocation');
const { findVerificationMap, verificationFor, residentAlertView } = require('./guardianVerify');

// Store only the submitter's choices. Never copy contact details into the audit trail.
const incident = id => 'SHARE_ALERT:' + id;
const reply = id => 'SHARE_RESPONSE:' + id;
function sharingLog(record, input, response = false) {
  const profile = input.shareProfile === true;
  const flags = response ? { profile } : {
    ...locationMeta(input), profile, point: input.shareLocation === true, evidence: input.shareEvidence === true,
  };
  return { userId: record.userId, action: (response ? reply : incident)(record.id),
    description: JSON.stringify(flags) };
}

function flags(log, userId) {
  if (!log || log.userId !== userId) return {};
  try { return JSON.parse(log.description) || {}; } catch { return {}; }
}

function contact(user) {
  const { id, name, role, email, phone, address, image } = user;
  return { id, name, role, email, phone, address, image, sharedProfile: true };
}

async function residentViews(db, alerts, viewer, details = false) {
  if (!alerts.length) return [];
  const actions = alerts.flatMap(a => [incident(a.id),
    ...(details ? (a.responses || []).map(r => reply(r.id)) : [])]);
  const [reviews, rows] = await Promise.all([
    findVerificationMap(db, alerts.map(a => a.id)),
    db.activityLog.findMany({ where: { action: { in: actions } },
      select: { userId: true, action: true, description: true } }),
  ]);
  const logs = new Map(rows.map(row => [row.action, row]));
  const eligible = a => a.isPublic === true && a.isFalseAlarm === false &&
    ['AKTIF', 'DIPROSES'].includes(a.status) && verificationFor(a.id, reviews).status !== 'DITOLAK';
  const ids = new Set();
  for (const a of alerts.filter(eligible)) {
    const opt = flags(logs.get(incident(a.id)), a.userId);
    if (opt.point === true || opt.evidence === true || (details && opt.profile === true)) ids.add(a.userId);
    if (details) for (const r of a.responses || []) {
      if (flags(logs.get(reply(r.id)), r.userId).profile === true) ids.add(r.userId);
    }
  }
  // Bulk endpoints never resolve additional contact data or profile images.
  const people = new Map();
  let pilot = false;
  if (ids.size) {
    ids.add(viewer.id);
    const users = await db.user.findMany({
      where: { id: { in: [...ids] }, isActive: true },
      select: { id: true, neighborhoodId: true, ...(details ? {
        role: true, name: true, email: true, phone: true, address: true, image: true,
      } : {}) },
    });
    for (const user of users) people.set(user.id, user);
    if (people.get(viewer.id)?.neighborhoodId === null) pilot = await db.neighborhood.count() === 0;
  }
  return alerts.map(a => {
    const log = logs.get(incident(a.id));
    const sharing = { explicit: Boolean(log) };
    const member = id => people.has(id) && people.get(id).neighborhoodId === a.neighborhoodId &&
      (Boolean(a.neighborhoodId) || (pilot && a.neighborhoodId === null));
    if (eligible(a) && member(viewer.id)) {
      const opt = flags(log, a.userId);
      if (member(a.userId)) {
        sharing.point = opt.point === true;
        sharing.evidence = opt.evidence === true;
        if (details && opt.profile === true) sharing.reporter = contact(people.get(a.userId));
      }
      if (details) {
        sharing.helpers = new Map();
        for (const r of a.responses || []) {
          if (member(r.userId) && flags(logs.get(reply(r.id)), r.userId).profile === true) {
            sharing.helpers.set(r.id, contact(people.get(r.userId)));
          }
        }
      }
    }
    const record = details && a.aiSummaries?.length
      ? { ...a, aiSummaries: a.aiSummaries.map(withAssessment) } : a;
    const view = residentAlertView(record, viewer, verificationFor(a.id, reviews), sharing);
    if (!view.locationApproximate) Object.assign(view, locationMeta(flags(log, a.userId)));
    return view;
  });
}

module.exports = { sharingLog, residentViews };
