// Manual preview check of the Groq contract. No requests to the app,
// database, client uploads, notifications, or persisted report.
if (process.env.VERCEL_ENV === 'preview' && process.env.VERCEL_GIT_COMMIT_REF === 'preview/photo-review-10mb-1228') {
  (async () => {
    const sharp = require('sharp');
    const { assess } = require('./src/utils/incidentAssessment');
    const { callGroq } = require('./src/utils/groqClient');
    const square = await sharp({create:{width:72,height:72,channels:3,background:'#1374B3'}}).png().toBuffer();
    const buffer = await sharp({create:{width:240,height:200,channels:3,background:'#fff'}})
      .composite([{input:square}]).jpeg().toBuffer();
    const fixture = { category:{name:'Kebakaran'}, title:'Api membesar di dapur',
      description:'Terlihat api menjalar di dapur. Belum diketahui ada yang terjebak.',
      photoUrl:'data:image/jpeg;base64,' + buffer.toString('base64') };
    const output = await assess(fixture,{analyzePhoto:true},async (prompt, text, options) => {
      const raw = await callGroq(prompt,text,options);
      const result = JSON.parse(raw);
      console.log('KGCHECK', options ? 'vision produced signal: '+(typeof result.signal==='string') : 'text produced risk: '+(typeof result.riskLevel==='string'));
      return raw;
    });
    console.log('KGCHECK',output.riskLevel,output.urgency,output.photoReview.match,output.photoReview.needsReview);
  })().catch(()=>console.log('KGCHECK provider unavailable'));
}
