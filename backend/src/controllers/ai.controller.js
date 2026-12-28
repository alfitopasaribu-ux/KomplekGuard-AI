const prisma = require('../config/database');
const { sendSuccess, sendError } = require('../utils/response');
const { assess, withAssessment } = require('../utils/incidentAssessment');

const inFlight = new Map();
async function analyzeOnce(alert, options) {
  const result = await assess(alert, options);
  const { summary, riskLevel, recommendedAction } = result;
  // The conditional update also arbitrates simultaneous Vercel instances.
  // Either both writes commit or the old record remains fully intact.
  return prisma.$transaction(async tx => {
    const claimed = await tx.alert.updateMany({
      where: { id: alert.id, userId: alert.userId, riskLevel: alert.riskLevel, aiSummary: alert.aiSummary },
      data: { aiSummary: summary, riskLevel },
    });
    if (!claimed.count) return null;
    await tx.aIIncidentSummary.create({
      data: {
        alertId: alert.id, summary, riskLevel, recommendedAction,
        rawAiResponse: JSON.stringify({ analysisVersion: 3, ...result }),
      },
    });
    return result;
  });
}

const fullAnalysis = async (req, res) => {
  res.set('Cache-Control', 'private, no-store');
  try {
    const { alertId, analyzePhoto, credentialPhoto } = req.body || {};
    if (typeof alertId !== 'string' || !alertId.trim()) {
      return sendError(res, 'ID laporan wajib diisi untuk analisis.', 400);
    }
    const alert = await prisma.alert.findUnique({
      where: { id: alertId },
      select: { id: true, userId: true, title: true, customCategory: true,
        description: true, aiSummary: true, riskLevel: true, photoUrl: true,
        category: { select: { name: true } } },
    });
    if (!alert) return sendError(res, 'Laporan tidak ditemukan.', 404);
    if (alert.userId !== req.user.id) {
      return sendError(res, 'Hanya pelapor dapat meminta analisis AI untuk laporan ini.', 403);
    }
    if (!alert.aiSummary || !alert.riskLevel) {
      if (!inFlight.has(alertId)) {
        inFlight.set(alertId, analyzeOnce(alert, { analyzePhoto, credentialPhoto })
          .finally(() => inFlight.delete(alertId)));
      }
      const result = await inFlight.get(alertId);
      if (result) return sendSuccess(res, 'Analisis AI berhasil', result);
    }
    const existing = await prisma.aIIncidentSummary.findFirst({
      where: { alertId }, orderBy: { createdAt: 'desc' },
      select: { summary: true, riskLevel: true, recommendedAction: true, rawAiResponse: true },
    });
    if (!existing && !alert.aiSummary) return sendError(res, 'Laporan tidak tersedia.', 404);
    return sendSuccess(res, 'Analisis AI telah tersedia (cache).', {
      summary: alert.aiSummary, riskLevel: alert.riskLevel,
      recommendedAction: 'Ikuti arahan petugas resmi.',
      ...withAssessment(existing), fromCache: true,
    });
  } catch {
    return sendError(res, 'Analisis belum tersedia. Coba lagi tanpa mengirim ulang laporan.', 503);
  }
};

module.exports = { fullAnalysis };
