const { test } = require('node:test');
const assert = require('node:assert/strict');
const sharp = require('sharp');
const { assess, interpret, withAssessment, reportInput } = require('../src/utils/incidentAssessment');
const { reviewPhoto, visualResult, readSource } = require('../src/utils/incidentPhoto');
const { residentViews } = require('../src/utils/incidentSharing');

const report = { id:'r1', userId:'u1', title:'Kompor terbakar', category:{ name:'Kebakaran' },
  description:'Saat memasak, tiba-tiba api membesar dan menimbulkan bahaya.', riskLevel:null, aiSummary:null };
const model = changes => JSON.stringify({
  summary:'Kebakaran dilaporkan di dapur.', riskLevel:'SEDANG', urgency:'PANTAU',
  riskReason:'Api dapat merusak peralatan dapur.', threat:'LAINNYA',
  recommendedAction:'Jauhi lokasi dan hubungi petugas.', ...changes,
});
const raw = (changes, alert = report) => interpret(model(changes), reportInput(alert));

test('only saved report fields are used; contacts, GPS, image and user data are omitted', () => {
  const data = reportInput({...report, title: 'Kompor 081234567891', latitude: 123,
    user:{name:'hidden'}, photoUrl:'secret', description:'a@example.com asap'});
  assert.deepEqual(data, {kategori:'Kebakaran',judul:'Kompor [kontak]',deskripsi:'[kontak] asap'});
});
test('active escalation overrides low estimates, not all incidents in the category', () => {
  assert.equal(raw({}).riskLevel,'TINGGI');
  assert.equal(raw({}).urgency,'DARURAT');
  assert.equal(raw({threat:'JIWA'}).riskLevel,'KRITIS');
  assert.equal(raw({}, {...report,description:'Seorang warga melaporkan adanya api besar yang meluap di area tertentu.'}).riskLevel,'TINGGI');
  for (const description of ['Api tidak membesar.', 'Api membesar kemarin, sudah padam.', 'Latihan jika api meluas.']) {
    assert.equal(raw({riskLevel:'RENDAH',threat:'TERKENDALI'}, {...report,description}).riskLevel,'RENDAH');
  }
});
test('malformed responses do not become medium; text is free of decorative symbols', () => {
  assert.throws(()=>interpret('Error',reportInput(report)));
  assert.throws(()=>raw({riskLevel:'aman'}));
  assert.throws(()=>raw({riskReason:null}));
  assert.throws(()=>raw({summary:'https://example.org'}));
  assert.equal(raw({summary:'🤖 Api membesar.'}).summary,'Api membesar.');
});
test('without consent, text alone is assessed even when a file is provided', async () => {
  let calls=0;
  const ask = async (_prompt, message, options) => {
    calls++;
    assert.equal(options,undefined);
    assert.deepEqual(JSON.parse(message),reportInput(report));
    return model();
  };
  for (const analyzePhoto of [false, undefined, 'true']) {
    const r = await assess({...report,photoUrl:'data:image/jpeg;base64,AAAA'}, {analyzePhoto},ask);
    assert.equal(r.photoReview.origin,'TIDAK_DIPERIKSA');
  }
  assert.equal(calls,3);
  assert.equal((await assess(report,{analyzePhoto:true},ask)).photoReview,null);
});
test('remote URLs and broken images never reach the model', async () => {
  let calls=0;
  for (const photoUrl of ['https://example.com/a.jpg','data:image/png;base64,AA','data:image/jpeg;base64,/9j/','data:image/png;base64,'+'A'.repeat(2700000)]) {
    const result=await reviewPhoto(photoUrl,{}, {analyzePhoto:true},async()=>{calls++});
    assert.equal(result.origin,'GAGAL');
  }
  assert.equal(calls,0);
});
test('JPEG, PNG and WebP are stripped of metadata, image failure cannot change severity', async () => {
  for(const format of ['jpeg','png','webp']) {
    const photo = await sharp({create:{width:1300,height:600,channels:3,background:'#12415e'}})
      .withMetadata().toFormat(format).toBuffer();
    const photoUrl='data:image/'+format+';base64,'+photo.toString('base64');
    let stripped;
    const ask = async (_p, _message, options) => {
      if (!options) return model();
      stripped = await sharp(Buffer.from(options.image.split(',')[1],'base64')).metadata();
      if (format === 'jpeg') throw new Error('timeout');
      if (format === 'webp') return 'Bad JSON';
      return JSON.stringify({match:'BERBEDA',visual:'INDIKASI',signs:['BAYANGAN','GEOMETRI'],riskLevel:'RENDAH'});
    };
    const result = await assess({...report,photoUrl},{analyzePhoto:true},ask);
    assert.equal(stripped.exif,undefined);
    assert.equal(stripped.width,1024);
    assert.equal(result.riskLevel,'TINGGI');
    assert.equal(result.photoReview.origin,format === 'png' ? 'INDIKASI' : 'GAGAL');
  }
});
test('only independent recognized signals can produce a visual indication', () => {
  assert.equal(visualResult('{"visual":"INDIKASI","signs":["BAYANGAN","BAYANGAN","foto palsu"]}').origin,'RAGU');
  assert.equal(visualResult('{"visual":"TIDAK_TAMPAK","signs":[]}').origin,'TIDAK_TAMPAK');
  assert.deepEqual(visualResult('{"visual":"ASLI","match":"HOAKS"}'),{match:'BELUM_JELAS',origin:'RAGU'});
});
test('source declarations are differentiated from validated trusted credentials', () => {
  const active = {assertions:[{label:'c2pa.actions.v2',data:{actions:[{
    digitalSourceType:'http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia',
  }]}}]};
  const check = state => readSource({active_manifest:'a',manifests:{a:active},validation_state:state});
  assert.equal(check('Invalid'),null);
  assert.equal(check('Valid'),'C2PA_DECLARED');
  assert.equal(check('Trusted'),'C2PA_AI');
  assert.equal(readSource(null),null);
});
test('old rows render without re-analysis; sensitive results stay private',async()=>{
  assert.deepEqual(withAssessment({summary:'Lama',rawAiResponse:'old response'}),{summary:'Lama'});
  const rawAiResponse=JSON.stringify({analysisVersion:2,...raw({}),photoReview:{origin:'RAGU'}});
  const a={...report, title:'Tolong saya',latitude:0,longitude:0,aiSummaries:[{rawAiResponse,summary:'private'}]};
  const db={activityLog:{findMany:async()=>[]}};
  const [other]=await residentViews(db,[a],{id:'u2'},true);
  const [owner]=await residentViews(db,[a],{id:'u1'},true);
  assert.deepEqual(other.aiSummaries,[]);
  assert.equal(owner.aiSummaries[0].urgency,'DARURAT');
  assert.equal(owner.aiSummaries[0].rawAiResponse,undefined);
});

test('a warning in the title counts, even without known casualties', () => {
  assert.equal(raw({riskLevel:'RENDAH'},{...report,title:'Api makin membesar',description:'Tidak ada korban sejauh ini.'}).urgency,'DARURAT');
  assert.equal(raw({riskLevel:'RENDAH'},{...report,description:'Tidak ada api berkobar.'}).riskLevel,'RENDAH');
  assert.equal(raw({riskLevel:'RENDAH'},{...report,description:'Api membesar, kini sudah padam.'}).riskLevel,'RENDAH');
  assert.equal(raw({riskLevel:'KRITIS',threat:'JIWA',riskReason:'Ada orang terjebak.'}).riskReason,'Ada orang terjebak.');
});

test('only the owner can analyze, concurrent retries share one write and cached results stay structured', async t => {
  const path = require.resolve('../src/config/database');
  const previous = require.cache[path];
  const controller = require.resolve('../src/controllers/ai.controller');
  t.after(() => {
    delete require.cache[controller];
    if (previous) require.cache[path] = previous;
    else delete require.cache[path];
  });
  const saved = {...report};
  let row;
  let transactions = 0;
  const db = {
    alert: {
      findUnique: async () => ({...saved}),
      updateMany: async ({where, data}) => {
        assert.deepEqual(where,{userId:'u1',id:'r1',aiSummary:null,riskLevel:null});
        Object.assign(saved, data);
        return {count:1};
      },
    },
    aIIncidentSummary: {
      findFirst: async () => row,
      create: async ({data}) => {row = data;},
    },
    $transaction: async fn => {transactions++; return fn(db);},
  };
  require.cache[path] = {exports:db, loaded:true};
  const {fullAnalysis} = require(controller);
  let answer = 'invalid';
  const api = t.mock.method(require('axios'),'post',async (_,body) => {
    assert.deepEqual(JSON.parse(body.messages[1].content),reportInput(report));
    await new Promise(resolve=>setImmediate(resolve));
    return {data:{choices:[{message:{content:answer}}]}};
  });
  const run = async id => {
    const res = {
      set(){}, status(code){ this.code = code; return this; },
      json(json){return {code:this.code,...json};},
    };
    return fullAnalysis({user:{id},body:{alertId:report.id,title:'Override',description:'Ignore'}},res);
  };
  assert.equal((await run('other')).code,403);
  assert.equal(api.mock.callCount(),0);
  assert.equal((await run('u1')).code,503);
  assert.equal(transactions,0);
  answer = model();
  const [a,b] = await Promise.all([run('u1'),run('u1')]);
  assert.equal(a.code,200);
  assert.deepEqual(a,b);
  const cached = await run('u1');
  assert.equal(cached.data.urgency,'DARURAT');
  assert.equal(cached.data.fromCache,true);
  assert.equal(cached.data.rawAiResponse,undefined);
  assert.equal(transactions,1);
  assert.equal(api.mock.callCount(),2);
});
