// Only known visual observations may enter public summaries. Never render OCR,
// faces, addresses, arbitrary model text, or AI-origin guesses as incident facts.
// A still image cannot establish where, when, or whether the event occurred.
const signals = {
  API_DAN_ASAP: ['nyala api dan asap tebal', 'Api dapat menyebar dan asap dapat membahayakan orang di sekitar.', 'fire'],
  API_TIDAK_TERKENDALI: ['nyala api yang tampak tidak terkendali', 'Api dapat menyebar ke benda di sekitarnya.', 'fire'],
  ASAP_TEBAL: ['asap tebal', 'Asap tebal dapat membahayakan orang di sekitar dan mengurangi jarak pandang.', 'urgent'],
  ORANG_TERANCAM: ['seseorang yang tampak dalam bahaya langsung', 'Orang yang terlihat mungkin membutuhkan pertolongan segera.', 'urgent'],
  ARUS_DERAS: ['arus air deras yang mengancam jalur atau bangunan', 'Arus dapat menyeret orang atau menghalangi evakuasi.', 'urgent'],
  LISTRIK_BERBAHAYA: ['percikan listrik atau kabel listrik yang rusak dan terbuka', 'Orang di sekitarnya berisiko tersengat listrik.', 'urgent'],
  RUNTUH: ['struktur yang tampak runtuh atau nyaris roboh', 'Orang di dekat struktur dapat tertimpa material.', 'urgent'],
  ANCAMAN_FISIK: ['ancaman fisik yang tampak sedang berlangsung', 'Orang di sekitar berisiko mengalami cedera serius.', 'urgent'],
  BAHAYA_LANGSUNG: ['tanda bahaya langsung bagi orang di sekitar', 'Ada potensi cedera serius jika kondisi tersebut masih berlangsung.', 'urgent'],
  POHON_TUMBANG: ['pohon atau dahan tumbang', 'Dahan dapat mengganggu akses atau membahayakan orang yang melintas.', 'local'],
  JALUR_TERHALANG: ['jalur yang terhalang', 'Hambatan dapat mengganggu akses pengguna jalan.', 'local'],
  GENANGAN: ['genangan air', 'Genangan dapat mengganggu akses di sekitar lokasi.', 'local'],
  KECELAKAAN: ['kendaraan yang tampak mengalami kecelakaan', 'Kondisi orang di lokasi dan akses jalan perlu diperiksa.', 'local'],
  KERUSAKAN: ['kerusakan pada benda atau bangunan'],
  KENDARAAN: ['kendaraan'],
  KOMPOR: ['kompor'],
  ORANG: ['seseorang'],
  HEWAN: ['hewan'],
  BANGUNAN: ['bangunan'],
  JALAN: ['jalan'],
};
const places = { DAPUR: 'di dapur', JALAN: 'di jalan', DALAM_RUANGAN: 'di dalam ruangan',
  LUAR_RUANGAN: 'di luar ruangan', BANGUNAN: 'di sekitar bangunan' };
const codes = obj => Object.keys(obj).concat('LAINNYA', 'TIDAK_JELAS').join('|');
const visualSchema = '"signal":"' + codes(signals) + '","place":"' + codes(places) + '"';

function observation(data) {
  const result = {};
  if (typeof data?.signal === 'string' && Object.hasOwn(signals, data.signal)) {
    result.signal = data.signal;
    if (typeof data.place === 'string' && Object.hasOwn(places, data.place)) result.place = data.place;
  }
  return result;
}

function combineEvidence(assessment, photo, context = {}) {
  if (!photo?.match) return assessment && { ...assessment, photoReview: photo };
  const { signal, place, match } = photo;
  const [subject, impact, kind] = signals[signal] || [];
  const different = match === 'BERBEDA';
  const unclear = match === 'BELUM_JELAS';
  const serious = kind === 'fire' || kind === 'urgent';
  // A drill or an explicitly resolved incident may include a photo of the
  // previous danger. Still surface it for review, but don't announce a new event.
  if (!assessment && !serious) return null;
  const past = context.resolved === true && !different;
  const visualUrgent = serious && !past;
  const review = different || serious || (kind === 'local' && !past);
  const visible = subject ? 'Foto memperlihatkan ' + subject +
    (place && signal !== place ? ' ' + places[place] : '') + '.' : '';
  const relation = different ? 'Isi foto berbeda dari uraian pelapor.'
    : unclear ? 'Kaitan foto dengan laporan belum jelas.' : '';
  const textSummary = assessment?.summary || 'Analisis teks belum tersedia. Penilaian sementara hanya berdasarkan foto.';
  let { riskLevel, urgency, recommendedAction, riskReason } = assessment || {};
  const textEmergency = urgency === 'DARURAT' || riskLevel === 'KRITIS';
  const textHigh = riskLevel === 'TINGGI' || riskLevel === 'KRITIS';
  const summary = [different ? 'Perlu pemeriksaan petugas.' : '', textSummary, visible, relation]
    .filter(Boolean).join(' ');

  if (visualUrgent) {
    if (!textHigh) riskLevel = 'TINGGI';
    // A conflicting attachment alone cannot prove an ongoing emergency.
    if (!textEmergency) urgency = different || unclear ? 'SEGERA' : 'DARURAT';
    riskReason = [textHigh ? riskReason : '', impact,
      'Petugas perlu memastikan kapan dan di mana foto diambil.'].filter(Boolean).join(' ');
    if (!textEmergency) {
      recommendedAction = kind === 'fire'
        ? 'Jika terjadi kebakaran, segera keluar dan hubungi pemadam dari tempat aman. Jangan kembali ke dalam.'
        : 'Jika ada bahaya langsung, menjauh dan hubungi layanan darurat dari tempat aman.';
    }
  } else if (serious && past) {
    riskReason += ' Foto dapat menunjukkan kondisi sebelumnya. Petugas perlu memastikan keadaan terkini.';
  } else if (kind === 'local' && !past) {
    if (riskLevel === 'RENDAH') {
      riskLevel = 'SEDANG';
      riskReason = impact;
      recommendedAction = 'Hindari area yang terdampak dan beri tahu petugas dari tempat aman.';
    } else riskReason += ' ' + impact;
  }
  if (review && urgency === 'PANTAU') urgency = 'SEGERA';
  if (different) {
    if (!visualUrgent) riskReason += ' Foto tidak mengonfirmasi kejadian yang dilaporkan.';
    const confirm = 'Petugas perlu segera mengonfirmasi kejadian dan lampiran kepada pelapor.';
    recommendedAction = textHigh || visualUrgent || kind === 'local'
      ? recommendedAction + ' ' + confirm : confirm;
  } else if (unclear && !visualUrgent) {
    riskReason += ' Foto belum cukup jelas untuk memastikan isi laporan.';
  }
  return { summary, riskLevel, urgency, riskReason, recommendedAction,
    provisional: review || assessment?.provisional === true,
    photoReview: { ...photo, provisional: review, needsReview: review } };
}
module.exports = { visualSchema, observation, combineEvidence };
