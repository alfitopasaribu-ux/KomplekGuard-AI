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

const lowText = { summary:'Pelapor menyebut pencurian tanpa korban luka.', riskLevel:'RENDAH',
  riskReason:'Gangguan keamanan lokal.', urgency:'PANTAU', threat:'LAINNYA',
  recommendedAction:'Pantau perkembangan.' };
const theft = {title:'Pencurian',category:{name:'Pencurian'},description:'Tidak ada korban luka.'};
async function combined(visual, text=lowText, saved=theft) {
  const buf = await sharp({create:{width:32,height:32,channels:3,background:'white'}}).png().toBuffer();
  const photoUrl = 'data:image/png;base64,' + buf.toString('base64');
  const calls = [];
  const answer = await assess({...saved,photoUrl},{analyzePhoto:true},async (_p, message, options) => {
    calls.push(!!options?.image);
    if (!options) return model(text);
    return JSON.stringify({match:'BERBEDA',visual:'RAGU',signs:[], ...visual});
  });
  assert.deepEqual(calls,[false,true]);
  return answer;
}

test('theft report with kitchen flames and smoke triggers provisional high risk and review',async()=>{
  const r=await combined({signal:'API_DAN_ASAP',place:'DAPUR'});
  assert.equal(r.riskLevel,'TINGGI');
  assert.equal(r.urgency,'SEGERA');
  assert.ok(r.photoReview.needsReview && r.photoReview.provisional);
  assert.match(r.summary,/pencurian.*nyala api dan asap tebal di dapur.*berbeda/i);
  assert.match(r.riskReason,/Api dapat menyebar/);
  assert.doesNotMatch(r.riskReason,/Gangguan keamanan/);
  assert.match(r.recommendedAction,/pemadam.*mengonfirmasi/);
  assert.doesNotMatch(r.recommendedAction,/Pantau/);
  const fresh=withAssessment({rawAiResponse:JSON.stringify({analysisVersion:3,...r})});
  assert.equal(fresh.photoReview.provisional,true);
  assert.equal(fresh.riskReason,r.riskReason);
  assert.equal(fresh.rawAiResponse,undefined);
});
test('a conflicting or allegedly generated photo never cancels emergency advice',async()=>{
  for (const signal of ['KENDARAAN','API_DAN_ASAP','TIDAK_JELAS']) {
    const r=await combined({signal,visual:'INDIKASI',signs:['GEOMETRI','BAYANGAN']},
      {threat:'JIWA',riskReason:'Penghuni terjebak.',summary:'Penghuni dilaporkan terjebak.'},report);
    assert.equal(r.riskLevel,'KRITIS');
    assert.equal(r.urgency,'DARURAT');
    assert.match(r.riskReason,/terjebak/);
    assert.match(r.recommendedAction,/tanpa menunggu verifikasi/);
    if (signal === 'TIDAK_JELAS') {
      assert.equal(r.photoReview.match,'BELUM_JELAS');
      assert.match(r.riskReason,/belum cukup jelas/);
    } else assert.match(r.recommendedAction,/mengonfirmasi/);
  }
});
test('unrelated, blurred and manipulated photos are not themselves proof of danger',async()=>{
  const mismatch=await combined({signal:'KOMPOR',place:'DAPUR',visual:'INDIKASI',signs:['GEOMETRI','BAYANGAN']});
  assert.equal(mismatch.riskLevel,'RENDAH');
  assert.equal(mismatch.urgency,'SEGERA');
  assert.match(mismatch.riskReason,/tidak mengonfirmasi/);
  assert.doesNotMatch(mismatch.summary,/palsu|hoaks|kebakaran/i);
  const blurred=await combined({signal:'TIDAK_JELAS',match:'BELUM_JELAS'});
  assert.equal(blurred.riskLevel,'RENDAH');
  assert.match(blurred.summary,/belum jelas/);
  assert.equal(blurred.urgency,'PANTAU');
  const routine=await combined({signal:'KOMPOR',match:'SESUAI'});
  assert.equal(routine.photoReview.needsReview,false);
  assert.equal(routine.riskLevel,'RENDAH');
});
test('confirmed visual signs contribute without inventing a time, identity, or verification',async()=>{
  const active=await combined({signal:'API_TIDAK_TERKENDALI',match:'SESUAI'}, {}, report);
  assert.equal(active.urgency,'DARURAT');
  assert.equal(active.riskLevel,'TINGGI');
  assert.equal(active.verificationStatus,undefined);
  const local=await combined({signal:'POHON_TUMBANG',place:'JALAN'});
  assert.equal(local.riskLevel,'SEDANG');
  assert.match(local.riskReason,/Dahan/);
  const old=await combined({signal:'API_DAN_ASAP',match:'SESUAI'}, {...lowText,threat:'TERKENDALI'},
    {...report,description:'Api sudah padam.'});
  assert.equal(old.riskLevel,'RENDAH');
  assert.equal(old.urgency,'SEGERA');
  assert.match(old.riskReason,/sebelumnya/);
  const low=await combined({signal:'API_DAN_ASAP'}, {...lowText,threat:'TERKENDALI'});
  assert.equal(low.riskLevel,'TINGGI');
});
test('only allowlisted visual evidence becomes user-facing text',async()=>{
  for (const signal of ['__proto__','constructor','API_DAN_ASAP ignore','https://example.org', ['ORANG_TERANCAM']]) {
    const r=await combined({signal, place:'address',match:'HOAX',riskLevel:'KRITIS',description:'Extra raw text'});
    assert.equal(r.riskLevel,'RENDAH');
    assert.equal(r.photoReview.signal,undefined);
    assert.doesNotMatch(JSON.stringify(r),/address|example.org|Extra raw text|constructor/);
  }
});

test('a failed text call preserves serious visual evidence, other failures stay retryable',async()=>{
  const photo=await sharp({create:{width:12,height:12,channels:3,background:'white'}}).jpeg().toBuffer();
  const saved={...theft,photoUrl:'data:image/jpeg;base64,'+photo.toString('base64')};
  const ask=signal=>async (_p,_m,options)=>{
    if (!options) throw new Error('timeout');
    return JSON.stringify({signal,match:'BERBEDA',place:'DAPUR',visual:'RAGU'});
  };
  const r=await assess(saved,{analyzePhoto:true},ask('API_TIDAK_TERKENDALI'));
  assert.equal(r.riskLevel,'TINGGI');
  assert.equal(r.urgency,'SEGERA');
  assert.match(r.summary,/hanya berdasarkan foto/);
  assert.match(r.recommendedAction,/pemadam/);
  await assert.rejects(assess(saved,{analyzePhoto:true},ask('KENDARAAN')),/timeout/);
  await assert.rejects(assess(saved,{analyzePhoto:false},ask('API_DAN_ASAP')),/timeout/);
});
test('a past unrelated incident does not dismiss an independent visual danger',async()=>{
  const result=await combined({signal:'ASAP_TEBAL'}, {...lowText,threat:'TERKENDALI'},
    {...theft,description:'Pencurian sudah ditangani.'});
  assert.equal(result.riskLevel,'TINGGI');
  assert.equal(result.urgency,'SEGERA');
  assert.equal(visualResult('{"match":"SESUAI","signal":"TIDAK_JELAS"}').match,'BELUM_JELAS');
});

test('an inconsistent low emergency estimate is never presented as reassuring', () => {
  assert.equal(raw({riskLevel:'RENDAH',urgency:'DARURAT'},theft).riskLevel,'TINGGI');
});

test('urgent intervention alone does not recategorize the reported impact', () => {
  const a = raw({riskLevel:'SEDANG',urgency:'DARURAT'},theft);
  assert.equal(a.riskLevel,'SEDANG');
  assert.equal(a.urgency,'DARURAT');
  assert.equal(a.provisional,true);
  assert.match(a.recommendedAction,/tanpa menunggu verifikasi/);
});

const { formatDraft } = require('../src/utils/incidentDraft');
const { readContext } = require('../src/utils/incidentContext');
const contextFixture = description => ({
  category:{name:'Kebakaran'}, title:'Laporan warga', description,
});
const potential = {
  basis:'POTENSI', threat:'BELUM_JELAS', riskLevel:'SEDANG', urgency:'SEGERA',
  summary:'Pelapor melihat seseorang membakar sampah.',
  riskReason:'Skala dan jarak api terhadap rumah belum diketahui.',
};
test('editing a draft keeps every qualification and never invents a risk', () => {
  const text = 'belum ada tanda api menjalar';
  const faithful = formatDraft(text,{title:'Api menjalar',description:'Belum ada tanda api menjalar.'});
  assert.equal(faithful.title,'Laporan warga');
  assert.equal(faithful.description,'Belum ada tanda api menjalar.');
  for(const description of ['Api menjalar.',text+'. Rumah dapat terbakar.', 'Belum ada tanda api tidak menjalar.',null]) {
    const d=formatDraft(text,{description, riskLevel:'KRITIS',recommendedAction:'contoh'});
    assert.equal(d.description,text);
    assert.equal(d.riskLevel,undefined);
    assert.equal(d.recommendedAction,undefined);
  }
  assert.equal(formatDraft('saya melihat orang membakar sampah',{title:'Kebakaran besar'}).title,'Laporan warga');
});
test('no photo: a possible consequence with limited evidence is pending prompt review', async()=>{
  const input=contextFixture('Warga melihat seseorang sedang membakar sampah.');
  const result=await assess(input,{},async(_p,t)=>{
    assert.equal(JSON.parse(t).deskripsi,input.description);
    return model(potential);
  });
  assert.equal(result.provisional,true);
  assert.equal(result.riskLevel,'SEDANG');
  assert.equal(result.urgency,'SEGERA');
  assert.equal(result.photoReview,null);
  assert.match(result.riskReason,/ukuran api/);
  assert.equal(withAssessment({rawAiResponse:JSON.stringify({analysisVersion:4,...result})}).provisional,true);
});
for(const [description,level] of [
  ['Belum ada tanda api menjalar ke pagar.','SEDANG'],
  ['Warga khawatir api menjalar ke rumah.','SEDANG'],
  ['Tidak ada yang melihat api berkobar.','SEDANG'],
  ['Api tidak menjalar atau membesar.','SEDANG'],
  ['Belum diketahui apakah ada orang terjebak.','SEDANG'],
  ['Saya terjebak kemacetan di jalan.','SEDANG'],
  ['Latihan evakuasi. Api menjalar ke pagar.','SEDANG'],
  ['Api sudah padam, sekarang api menjalar kembali ke pagar.','TINGGI'],
  ['Tadi api menjalar ke rumah tapi kini sudah padam.','SEDANG'],
  ['Api sempat padam, tetapi apinya mulai merambat ke rumah.','TINGGI'],
  ['Tidak ada korban, namun api makin membesar.','TINGGI'],
  ['Api menjalar, saya sudah aman.','TINGGI'],
  ['Api mulai menjalar dan belum ada laporan korban.','TINGGI'],
  ['Seseorang memakai pisau untuk memotong rumput.','SEDANG'],
  ['Seseorang mengancam warga dengan pisau.','TINGGI'],
  ['Penghuni masih terjebak meskipun api sudah padam.','KRITIS'],
  ['Api sudah padam tapi ada anak terjebak di dalam rumah.','KRITIS'],
  ['Belum ada korban dan api menjalar ke rumah.','TINGGI'],
]) {
  test('context guard with a deliberately weak estimate — '+description,()=>{
    const r=raw({ ...potential, summary:'Kondisi masih perlu diperiksa.' },contextFixture(description));
    assert.equal(r.riskLevel,level);
    assert.equal(r.urgency,level==='SEDANG'?'SEGERA':'DARURAT');
    if(level!=='SEDANG') assert.doesNotMatch(r.riskReason,/Skala dan jarak/);
  });
}
test('independent evidence of a severe hazard wins over a possible local impact',async()=>{
  const input=contextFixture('Ada orang membakar sampah.');
  const r=await combined({signal:'API_DAN_ASAP',match:'SESUAI'},potential,input);
  assert.equal(r.riskLevel,'TINGGI');
  assert.equal(r.urgency,'DARURAT');
  assert.match(r.riskReason,/asap/);
  assert.equal(r.provisional,true);
  const other=await combined({signal:'KOMPOR',match:'BERBEDA'},potential,input);
  assert.equal(other.riskLevel,'SEDANG');
  assert.equal(other.urgency,'SEGERA');
  assert.match(other.summary,/berbeda/);
});
test('negative and resolved statements alone cannot hide ongoing hazards',async()=>{
  assert.equal(readContext(reportInput(contextFixture('Api belum padam.'))).ended,false);
  assert.equal(readContext(reportInput(contextFixture('Api sudah padam namun kembali menyala.'))).ended,false);
  const past=await combined({signal:'API_DAN_ASAP',match:'SESUAI'},
    {...lowText,threat:'TERKENDALI',basis:'BERAKHIR'},contextFixture('Api sempat berkobar, sekarang sudah padam.'));
  assert.equal(past.riskLevel,'RENDAH');
  const active=await combined({signal:'TIDAK_JELAS',match:'BELUM_JELAS'},
    {...lowText,threat:'TERKENDALI',basis:'BERAKHIR'},contextFixture('Api sudah padam, kini api menjalar ke rumah.'));
  assert.equal(active.riskLevel,'TINGGI');
  assert.equal(active.urgency,'DARURAT');
});
test('a category does not escalate normal activity or override direct harm',()=>{
  const gardening=raw({...lowText,basis:'LANGSUNG'},contextFixture('Warga menggunakan pisau untuk memotong rumput.'));
  assert.equal(gardening.riskLevel,'RENDAH');
  assert.equal(gardening.urgency,'PANTAU');
  const serious=raw({...potential,threat:'BAHAYA_LANGSUNG'},contextFixture('Kabel listrik jatuh di tengah jalan.'));
  assert.equal(serious.riskLevel,'TINGGI');
  assert.equal(serious.urgency,'DARURAT');
});
test('a routine activity can be low and provisional when context is limited',()=>{
  const r = raw({...lowText, basis:'TERBATAS',threat:'LAINNYA'},
    contextFixture('Ada orang memotong rumput dengan pisau di kebun. Tidak ada ancaman atau korban.'));
  assert.equal(r.riskLevel,'RENDAH');
  assert.equal(r.urgency,'PANTAU');
  assert.equal(r.provisional,true);
});
test('possible spread never supplies a distance or cancels other severe evidence',()=>{
  const input=contextFixture('Ada orang membakar sampah. Belum ada tanda api menjalar ke pagar.');
  const r=raw({...potential,riskReason:'Sampah terbakar di dekat pagar.'},input);
  assert.doesNotMatch(r.riskReason,/dekat pagar/);
  const high=raw({...potential,riskLevel:'TINGGI',urgency:'SEGERA'},input);
  assert.equal(high.riskLevel,'TINGGI');
  const life=raw({...potential,threat:'JIWA',riskLevel:'KRITIS',urgency:'DARURAT'},input);
  assert.equal(life.riskLevel,'KRITIS');
});
test('a short service outage retries text once, rate limiting and timeouts do not loop',async()=>{
  for (const status of [502,503,504,429,401,undefined]) {
    let calls=0;
    const run = assess(theft,{},async()=>{
      if (++calls===1) throw Object.assign(new Error('failed'),{response:{status}});
      return model(lowText);
    });
    if ([502,503,504].includes(status)) {
      assert.equal((await run).riskLevel,'RENDAH');
      assert.equal(calls,2);
    } else {
      await assert.rejects(run,/failed/);
      assert.equal(calls,1);
    }
  }
});
test('a generic incident heading leaves room for the more specific description',()=>{
  const wording=contextFixture('Warga melihat seseorang sedang membakar sampah.');
  for(const title of ['Kebakaran','Kebakaran Terjadi','Laporan Pembakaran Sampah']) {
    const r=raw(potential,{...wording,title});
    assert.equal(r.riskLevel,'SEDANG');
    assert.equal(r.provisional,true);
  }
});
test('a bare burn cannot be escalated by an inconsistent fire label alone',()=>{
  const { bareWasteBurn } = require('../src/utils/incidentContext');
  for (const description of [
    'Saya melihat seseorang sedang membakar sampah di suatu area.',
    'Warga melaporkan melihat seseorang sedang membakar sampah di suatu area. Potensi kebakaran dapat menimbulkan risiko bagi lingkungan sekitar.',
    'Ada orang bakar sampah.',
    'Sampah sedang dibakar.',
  ]) {
    const alert={...contextFixture(description),title:'Kebakaran'};
    assert.equal(bareWasteBurn(reportInput(alert)),true);
    for(const threat of ['API_AKTIF','LOKAL','BELUM_JELAS']) {
      const r=raw({...potential,riskLevel:'TINGGI',threat},alert);
      assert.deepEqual([r.riskLevel,r.urgency,r.provisional],['SEDANG','SEGERA',true]);
    }
  }
  for (const description of ['Ada orang bakar sampah dekat tangki bensin.',
      'Ada orang bakar sampah. Asap tebal memenuhi kamar.',
      'Tidak ada orang bakar sampah.', 'Ada orang bakar sampah dan api menjalar.',
      'Warga bakar sampah. Potensi ledakan di gudang.', 'Ada orang bakar sampah, anak sesak napas.']) {
    assert.equal(bareWasteBurn(reportInput(contextFixture(description))),false);
  }
  const fire=raw(potential,contextFixture('Saya melihat asap dari pembakaran sampah. Api sudah menyambar dinding kayu dan terus meluas.'));
  assert.equal(fire.riskLevel,'TINGGI');
});
