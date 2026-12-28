// Narrow, independent backstop for explicit, current hazards. Absence of a
// match never establishes safety. The model still evaluates other language,
// exposure, scale, context, and hazards not covered by these phrases.
const normalize = s => s.toLowerCase().replace(/\s+/g, ' ').trim();
const uncertain = /\b(tidak|tak|belum|bukan|gak|nggak|ga|tanpa|takut|khawatir|dikhawatirkan|mungkin|kemungkinan|bisa|dapat|potensi|berpotensi|risiko|bila|kalau|jika|agar|supaya|jangan|andai|seandainya|misalnya|mencegah|apakah|latihan|simulasi|contoh|hoaks|palsu|kemarin|dulu|sebelumnya|tadi|sempat)\b/;
const spread = /\b(?:api(?:nya)?\s+(?:(?:semakin|makin|terus|masih|mulai|sudah|telah|sedang|besar|yang|kembali|lagi)\s+){0,4}(?:membesar|menjalar|merambat|merembet|menyambar|melalap|menyebar|meluas|meluap|berkobar|tak terkendali|tidak terkendali|belum terkendali)|kebakaran (?:masih |sedang )?(?:berlangsung|terjadi|meluas)|(?:rumah|gedung|bangunan) (?:sedang |masih |mulai )?terbakar)\b/;
const trapped = /\b(?:orang|anak|bayi|warga|penghuni|lansia|korban|keluarga|saya|kami|dia) (?:yang |masih |sedang |ikut )*(?:terjebak|terperangkap|tertimbun)\b(?! (?:di |dalam )?(?:macet|kemacetan|antrean|penipuan|utang|hujan)\b)/;
const assault = /\b(?:mengancam|menyerang|menodong|mengejar) (?:seorang |para )?(?:orang|warga|tetangga|saya|kami|anak|penghuni)\b/;
const resolved = /\b(?:(?:sudah|telah|berhasil|kini) (?:benar-benar |sepenuhnya )?(?:padam|terkendali|dipadamkan|berakhir|ditangani|aman)|kejadian lama|foto lama)\b/;
const ongoing = /\b(?:masih (?:berlangsung|menyala|terbakar|ada korban|ada asap)|kembali (?:menyala|terbakar)|(?:belum|tidak) (?:padam|terkendali)|menyala (?:lagi|kembali))\b/;

function affirmative(part, pattern) {
  const hit = pattern.exec(part);
  if (!hit) return false;
  const before = part.slice(0, hit.index);
  const after = part.slice(hit.index + hit[0].length);
  return !uncertain.test(before) &&
    !/^\s*(?:\?|(?:kemarin|dulu|sebelumnya|tadi|pada simulasi|dalam latihan)\b)/.test(after) &&
    !/\b(?:menit|jam|hari) (?:yang )?lalu\b/.test(after);
}

function readContext(report) {
  // A generic heading is only a label. Keep specific warnings from
  // the title, then process the more detailed narrative in reported order.
  const title = /^(?:laporan )?kebakaran(?: terjadi)?[.!]?$/i.test(report.judul.trim()) ? '' : report.judul;
  const text = normalize(title + '. ' + report.deskripsi);
  const clauses = text.split(/[,.;!]+|\b(?:tapi|tetapi|namun|ternyata|sekarang|kini|kemudian|sedangkan|padahal|saat ini|dan (?=(?:api|ada|orang|warga|anak|penghuni|sudah|telah)\b))\b/);
  let fire = false, life = false, violence = false, ended = false;
  let drill = false;
  for (const part of clauses) {
    if (/\b(?:latihan|simulasi|contoh)\b/.test(part)) drill = true;
    if (/\b(?:bukan (?:latihan|simulasi)|nyata|sungguhan|betulan)\b/.test(part)) drill = false;
    if (drill) continue;
    if (affirmative(part, spread)) {
      fire = true;
      ended = false;
    }
    if (affirmative(part, trapped)) life = true;
    if (affirmative(part, assault) && /\b(pisau|senjata|parang|golok|pistol)\b/.test(part)) violence = true;
    if (affirmative(part, resolved) && !/\b(?:saya|kami|pelapor|korban|warga) (?:sudah|telah) aman\b/.test(part)) {
      ended = true;
      fire = false;
    }
    if (ongoing.test(part)) ended = false;
    if (affirmative(part, /\b(?:semua|korban|penghuni|warga) (?:sudah |telah |berhasil )+(?:keluar|dievakuasi|diselamatkan)\b/)) life = false;
  }
  return { fire, life, violence, ended: (ended || drill) && !life && !violence && !fire };
}

// A bare activity can be mistaken for a confirmed spreading fire even
// when the model also says POTENSI. Match the entire observation, never
// just the occurrence of "sampah". Unrecognized details keep full triage.
function bareWasteBurn(report) {
  const title = normalize(report.judul).replace(/[.!]+$/, '');
  if (!/^(?:laporan )?(?:kebakaran(?: terjadi)?|pembakaran sampah|(?:orang )?(?:mem)?bakar sampah|warga)$/.test(title)) return false;
  const [observation, ...rest] = normalize(report.deskripsi)
    .split(/[.,;!?]+/).map(s => s.trim()).filter(Boolean);
  if (!observation) return false;
  const activity = /^(?:(?:saya|aku|kami|warga|pelapor|melaporkan|melihat|lihat|ada|terlihat|orang|seseorang|seorang|yang|sedang|lagi|hanya|cuma) )*(?:(?:mem|nge)?bakar sampah|pembakaran sampah|sampah (?:sedang )?dibakar)(?: di (?:suatu area|area tersebut))?$/;
  if (!activity.test(observation)) return false;
  // Generic possibilities are not evidence of exposure. A concrete object,
  // person, change of state, negation or location removes this exception.
  return rest.every(s => /^(?:potensi|kemungkinan|risiko|dapat|bisa) (?:kebakaran|dapat|bisa|menimbulkan|terjadi|risiko|bahaya|bagi|lingkungan|sekitar| )+$/.test(s));
}

module.exports = { readContext, bareWasteBurn };
