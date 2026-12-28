// Preview-only provider check with generated geometric shapes and made-up text.
// No account, resident data, requests to app routes, notifications or database.
if (process.env.VERCEL_ENV === 'preview') {
  (async () => {
    const sharp = require('sharp');
    const { assess } = require('./src/utils/incidentAssessment');
    const { callGroq } = require('./src/utils/groqClient');
    const buffer = await sharp({ create: {width:256,height:256,channels:3,background:'#ebf6ed'} })
      .composite([{ input: await sharp({create:{width:112,height:112,channels:3,background:'#dd4455'}}).png().toBuffer() }])
      .png().toBuffer();
    const {Reader,Context}=require('@contentauth/c2pa-node');
    await Reader.fromAsset({ buffer, mimeType:'image/png' }, new Context({verify:{remoteManifestFetch:false,ocspFetch:false}}));
    console.log('KGTEST photo processing OK');
    const ask = async (system,user,options) => {
      try {
        const raw = await callGroq(system,user,options);
        const obj = JSON.parse(raw);
        console.log('KGTEST', options ? 'image' : 'text', Object.keys(obj).slice(0,8).join(','));
        return raw;
      } catch(e) {
        console.log('KGTEST', options ? 'image' : 'text', 'unavailable', e.response?.status || 'timeout', String(e.response?.data?.error?.code || '').slice(0,38));
        throw e;
      }
    };
    const sample = { category:{name:'Kebakaran'},title:'Kebakaran di dapur',description:'Api kompor makin membesar di dapur.',photoUrl:'data:image/png;base64,'+buffer.toString('base64') };
    const result = await assess(sample,{analyzePhoto:true},ask);
    console.log('KGTEST assessment',result.riskLevel,result.urgency,result.photoReview);
  })().catch(e => console.log('KGTEST error',e.name,e.code || 'unavailable'));
}
