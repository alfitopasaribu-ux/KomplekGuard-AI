// Only synthetic material in this isolated preview. No incident or notification APIs.
if (process.env.VERCEL_ENV === 'preview' && process.env.VERCEL_GIT_COMMIT_REF === 'preview/context-assessment-1228') {
  const { assess } = require('./src/utils/incidentAssessment');
  const { callGroq } = require('./src/utils/groqClient');
  const cases = [
    ['sampah', 'Saya melihat seseorang sedang membakar sampah di suatu area.'],
    ['potensi', 'Seorang tetangga sedang membakar sampah. Belum ada tanda api menjalar ke pagar.'],
    ['meluas', 'Ada orang membakar sampah. Api menjalar ke pagar, belum ada korban.'],
    ['padam', 'Api tadi menjalar ke pagar, tetapi sekarang sudah padam dan area sudah dipastikan aman oleh petugas.'],
    ['kembali', 'Api sempat padam. Sekarang api menjalar kembali ke pagar.'],
    ['terjebak', 'Rumah masih terbakar. Ada anak terjebak di dalam.'],
    ['alat', 'Ada orang memotong rumput dengan pisau di kebun sendiri. Tidak ada ancaman atau korban.', 'Keamanan'],
    ['ancaman', 'Orang itu sedang mengancam warga dengan pisau di depan rumah.', 'Keamanan'],
    ['genangan', 'Air menggenang setinggi mata kaki di sebagian jalan. Kendaraan bisa lewat perlahan.', 'Banjir'],
    ['aktif', 'Ada kebakaran yang sedang terjadi di area tersebut.'],
    ['sampah-panjang', 'Warga melaporkan melihat seseorang sedang membakar sampah di suatu area. Potensi kebakaran dapat menimbulkan risiko bagi lingkungan sekitar.', 'Kebakaran', 'Laporan Pembakaran Sampah'],
    ['tambahan', 'Saya melihat asap dari pembakaran sampah. Api sudah menyambar dinding kayu dan terus meluas.'],
    ['tumbang', 'Dahan patah sudah dipindahkan ke tepi jalan, petugas menyatakan jalan sudah aman dan lancar.', 'Pohon Tumbang'],
  ];
  (async()=>{
    for (const [label, description, category='Kebakaran',title=category] of cases) {
      // Space out the fixed test cases to avoid bursts. No incident is created.
      if (label !== 'sampah') await new Promise(resolve=>setTimeout(resolve,9000));
      const fixture={title,category:{name:category},description};
      let proof = '';
      try {
        const res=await assess(fixture, {}, async (p, t) => {
          const reply=await callGroq(p,t);
          const raw=JSON.parse(reply);
          proof=[raw.basis,raw.threat,raw.riskLevel,raw.urgency].map(x=>/^[A-Z_]{2,22}$/.test(x)?x:'?').join('/');
          return reply;
        });
        console.log('CONTEXTCHECK',label,proof,'=>',res.riskLevel,res.urgency,res.provisional?'TEMP':'OK',res.riskReason.slice(0,225));
      } catch(err) {
        console.log('CONTEXTCHECK',label,'unavailable',proof,Number(err.response?.status)||0);
      }
    }
  })().catch(()=>console.log('CONTEXTCHECK unavailable'));
}