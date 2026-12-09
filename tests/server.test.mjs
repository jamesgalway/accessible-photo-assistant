import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp,rm,readFile,readdir } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { createApp } from '../server/main.mjs';
import { GoogleGateway } from '../server/google.mjs';
import { validateBestSelection,validateContract,validateSelection } from '../server/contracts.mjs';

const contract={id:'c1',subject:'妈妈和花',requirements:['妈妈和旁边的花同时入镜'],trigger:'画面清楚时'};
test('business rejection stays a rejection and does not trigger fallback',async()=>{
  const calls=[];
  const fake=async(url)=>{calls.push(url);return {ok:true,json:async()=>({candidates:[{finishReason:'STOP',content:{parts:[{text:JSON.stringify({checks:[{id:'p1',pass:false,score:0.4,reason:'花没有入镜'}]})}]}}]})};};
  const gateway=new GoogleGateway({GEMINI_API_KEY:'test'},fake);
  const result=await gateway.assess({contract,candidates:[{id:'p1',image:'YWJj'}]});
  assert.equal(calls.length,1);assert.deepEqual(result.result.selected,[]);assert.equal(result.fallback,false);
});

test('paired phone receives in-memory direct Google configuration',async()=>{
  const server=createApp({APP_ACCESS_TOKEN:'phone-token',GEMINI_API_KEY:'private-key',GOOGLE_API_BASE:'https://google.test/v1beta/',GOOGLE_FALLBACK_MODEL:'lite-test'});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const base='http://127.0.0.1:'+server.address().port;
  try {
    assert.equal((await fetch(base+'/api/direct-google-config')).status,401);
    const response=await fetch(base+'/api/direct-google-config',{headers:{Authorization:'Bearer phone-token'}});
    assert.equal(response.status,200);
    assert.deepEqual(await response.json(),{apiKey:'private-key',apiBase:'https://google.test/v1beta',model:'lite-test',thinkingLevel:'MINIMAL'});
  } finally { await new Promise(resolve=>server.close(resolve)); }
});

test('private audit links contract, real candidate hashes, selected result and client progress',async()=>{
  const directory=await mkdtemp(path.join(tmpdir(),'family-photo-audit-'));
  const result={result:{checks:[{id:'p1',pass:true,score:0.6},{id:'p2',pass:true,score:0.9}],selected:[{id:'p2',pass:true,score:0.9}]},model:'test'};
  const server=createApp({APP_ACCESS_TOKEN:'audit-token',DATA_DIR:directory},{assess:async()=>result});
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const base='http://127.0.0.1:'+server.address().port;
  const headers={'Content-Type':'application/json',Authorization:'Bearer audit-token'};
  try {
    const candidates=['p1','p2'].map(id=>({id,image:'YWJj',originalSHA256:'a'.repeat(64)}));
    const assessed=await (await fetch(base+'/api/assess',{method:'POST',headers,body:JSON.stringify({contract,candidates})})).json();
    assert.deepEqual(assessed.result.selected,result.result.selected);
    const row=JSON.parse(await readFile(path.join(directory,'diagnostics','assess-'+assessed.assessmentID,assessed.assessmentID+'.json'),'utf8'));
    assert.equal(row.contract.id,contract.id);assert.equal(row.candidates[0].modelImageSHA256.length,64);
    assert.equal(row.candidates[0].originalSHA256,'a'.repeat(64));
    assert.equal((await readFile(path.join(directory,'diagnostics/candidates/c1/p1.jpg'))).toString(),'abc');
    const event={id:'e1',sessionID:'s1',event:'photo_saved',time:'2026-11-14',details:{candidateID:'p2',savedCount:1}};
    assert.equal((await fetch(base+'/api/events',{method:'POST',headers,body:JSON.stringify(event)})).status,200);
    const stored=JSON.parse(await readFile(path.join(directory,'diagnostics/s1/e1.json'),'utf8'));
    assert.equal(stored.details.savedCount,1);
    assert.equal((await fetch(base+'/api/events',{method:'POST',headers,body:JSON.stringify({...event,sessionID:'../wrong'})})).status,400);
    assert.equal((await fetch(base+'/api/events',{method:'POST',body:JSON.stringify(event)})).status,401);
  } finally { await new Promise(resolve=>server.close(resolve));await rm(directory,{recursive:true,force:true}); }
});
test('technical primary failure uses Lite; no other provider is contacted',async()=>{
  const calls=[];const fake=async(url)=>{calls.push(url);return calls.length===1?{ok:false,status:503,json:async()=>({})}:{ok:true,json:async()=>({candidates:[{finishReason:'STOP',content:{parts:[{text:'{"brief":"有一棵树","detail":"树旁有一条小路"}'}]}}]})};};
  const gateway=new GoogleGateway({GEMINI_API_KEY:'test'},fake);
  const result=await gateway.describe({image:'YWJj',profiles:[]});
  assert.equal(result.fallback,true);assert.match(calls[0],/gemini-4-hydrogen/);assert.match(calls[1],/gemini-3.5-flash-lite/);
});
test('phone album quick detail calls Lite directly without starting the slower primary',async()=>{
  const calls=[];
  const gateway=new GoogleGateway({GEMINI_API_KEY:'test'},async(url,options)=>{
    calls.push({url,body:JSON.parse(options.body)});
    return {ok:true,json:async()=>({candidates:[{finishReason:'STOP',content:{parts:[{text:'{"brief":"白色遥控器","detail":"白色遥控器横放在柜面上。"}'}]}}]})};
  });
  const result=await gateway.describe({image:'YWJj',profiles:[],quickDescription:true});
  assert.equal(calls.length,1);assert.match(calls[0].url,/gemini-3.5-flash-lite/);
  assert.deepEqual(calls[0].body.generationConfig.thinkingConfig,{thinkingLevel:'MINIMAL',includeThoughts:false});
  assert.equal(result.thinkingLevel,'MINIMAL');
  assert.equal(result.fallback,false);assert.equal(result.result.detail,'白色遥控器横放在柜面上。');
});
test('invented candidate IDs cannot be selected and duplicate verdicts are invalid',()=>{
  assert.throws(()=>validateSelection({checks:[{id:'invented',pass:true,score:1}]},[{id:'real'}]));
  assert.throws(()=>validateSelection({checks:[{id:'a',pass:true,score:1},{id:'a',pass:true,score:0.5}]},[{id:'a'},{id:'b'}]));
  const candidates=[{id:'a'},{id:'b'},{id:'c'}];
  assert.equal(validateBestSelection({selected:'b'},candidates).selected[0].id,'b');
  assert.equal(validateBestSelection({winner:{candidateID:'c'}},candidates).selected[0].id,'c');
  assert.equal(validateBestSelection({selected:[{id:'a',reason:'optional'}]},candidates).selected[0].id,'a');
  assert.throws(()=>validateBestSelection({selected:'invented'},candidates),/照片编号/);
  assert.throws(()=>validateBestSelection({reason:'b is best'},candidates),/照片编号/);
  assert.equal(validateContract({...contract,targetCount:99}).targetCount,3);
});
test('model truncation is technical failure, never a negative photo verdict',async()=>{
  let calls=0;const gateway=new GoogleGateway({GEMINI_API_KEY:'test'},async()=>({ok:true,json:async()=>{calls++;return {candidates:[{finishReason:'MAX_TOKENS',content:{parts:[{text:'{"checks":[]}'}]}}]};}}));
  await assert.rejects(()=>gateway.assess({contract,candidates:[{id:'p1',image:'YWJj'}]}),/完整/);assert.equal(calls,1);
});

test('capture qualification and best-of-three both use Lite directly and retain ranked results',async()=>{
  const calls=[];
  const gateway=new GoogleGateway({GEMINI_API_KEY:'test',GOOGLE_PRIMARY_MODEL:'gemini-4-hydrogen'},async(url,options)=>{
    calls.push({url,body:JSON.parse(options.body)});
    const checks=[{id:'a',pass:true,score:0.7,reason:'符合合同'},{id:'b',pass:true,score:0.95,reason:'最贴近合同且最清楚'},{id:'c',pass:true,score:0.8,reason:'符合合同'}];
    const text=calls.length===1?JSON.stringify({checks}):JSON.stringify({selected:'b'});
    return {ok:true,json:async()=>({candidates:[{finishReason:'STOP',content:{parts:[{text}]} }]})};
  });
  const candidates=['a','b','c'].map(id=>({id,image:'YWJj'}));
  await gateway.assess({contract,candidates,stage:'qualify'});
  const result=await gateway.assess({contract,candidates,stage:'best_of_three'});
  assert.equal(calls.length,2);assert.ok(calls.every(x=>x.url.includes('gemini-3.5-flash-lite')));
  assert.deepEqual(calls.map(x=>x.body.generationConfig.thinkingConfig),[
    {thinkingLevel:'LOW',includeThoughts:false},{thinkingLevel:'MEDIUM',includeThoughts:false}
  ]);
  assert.equal(result.thinkingLevel,'MEDIUM');
  assert.equal(result.fallback,false);assert.equal(result.result.selected[0].id,'b');
  assert.match(calls[1].body.contents[0].parts[0].text,/只返回JSON/);
  await assert.rejects(()=>gateway.assess({contract,candidates:candidates.slice(0,2),stage:'best_of_three'}),/恰好/);
  assert.equal(calls.length,2);
});

test('older clients can still require original uploads before reviewing and archive the winner',async()=>{
  const directory=await mkdtemp(path.join(tmpdir(),'family-photo-originals-'));
  let reviewed=0;
  const gateway={assess:async input=>{reviewed++;const checks=input.candidates.map((p,i)=>({id:p.id,pass:true,score:i===1?1:0.5,reason:'符合合同'}));return {model:'gemini-3.5-flash-lite',result:{checks,selected:[checks[1],checks[0],checks[2]]}};}};
  const server=createApp({APP_ACCESS_TOKEN:'original-test',DATA_DIR:directory},gateway);
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const base='http://127.0.0.1:'+server.address().port;
  const post=async(route,body)=>fetch(base+route,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer original-test'},body:JSON.stringify(body)});
  const pictures=['a','b','c'].map((id,index)=>{const bytes=Buffer.from([255,216,index,255,217]);return {id,bytes,image:bytes.toString('base64'),originalSHA256:createHash('sha256').update(bytes).digest('hex')};});
  const candidates=pictures.map(({id,image,originalSHA256})=>({id,image,originalSHA256}));
  try {
    assert.equal((await post('/api/assess',{contract,candidates,requireOriginals:true})).status,409);assert.equal(reviewed,0);
    for(const p of pictures){
      const response=await post('/api/candidate-upload',{id:p.id,contract,image:p.image});
      const value=await response.json();assert.equal(value.uploaded,true);assert.equal(value.sha256,p.originalSHA256);
    }
    const selected=await (await post('/api/assess',{contract,candidates,requireOriginals:true,stage:'best_of_three'})).json();
    assert.equal(selected.result.selected[0].id,'b');
    const saved=await (await post('/api/capture-save',{id:'b',contractID:contract.id,candidateUploaded:true})).json();
    assert.equal(saved.sha256,pictures[1].originalSHA256);
    assert.deepEqual(await readFile(path.join(directory,'captures/c1/b.jpg')),pictures[1].bytes);
    assert.deepEqual(await readdir(path.join(directory,'captures/c1')),['b.jpg']);
    assert.equal((await readdir(path.join(directory,'candidates/c1'))).filter(x=>x.endsWith('.jpg')).length,3);
    assert.equal((await post('/api/candidate-upload',{id:'b',contract,image:pictures[0].image})).status,409);
  } finally {await new Promise(resolve=>server.close(resolve));await rm(directory,{recursive:true,force:true});}
});

test('preview-only review needs no original upload and retains only the winning preview',async()=>{
  const directory=await mkdtemp(path.join(tmpdir(),'family-photo-preview-only-'));
  let winner='b';
  const gateway={assess:async input=>{
    const checks=input.candidates.map(p=>({id:p.id,pass:true,score:p.id===winner?1:0.5}));
    return {model:'gemini-3.5-flash-lite',result:{checks,selected:[...checks].sort((a,b)=>b.score-a.score)}};
  }};
  const server=createApp({APP_ACCESS_TOKEN:'preview-test',DATA_DIR:directory},gateway);
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const base='http://127.0.0.1:'+server.address().port;
  const post=async body=>fetch(base+'/api/assess',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer preview-test'},body:JSON.stringify(body)});
  const candidates=['a','b','c'].map(id=>({id,image:Buffer.from('preview-'+id).toString('base64'),originalSHA256:'a'.repeat(64)}));
  try {
    const response=await post({contract,candidates,stage:'qualify',reviewStorage:'selected_preview'});
    assert.equal(response.status,200);
    await assert.rejects(()=>readdir(path.join(directory,'candidates')),e=>e.code==='ENOENT');
    await assert.rejects(()=>readdir(path.join(directory,'diagnostics/candidates')),e=>e.code==='ENOENT');
    const final=await (await post({contract,candidates,stage:'best_of_three',reviewStorage:'selected_preview'})).json();
    assert.equal(final.result.selected[0].id,'b');
    assert.deepEqual(await readdir(path.join(directory,'diagnostics/candidates/c1')),['b.jpg']);
    assert.equal((await readFile(path.join(directory,'diagnostics/candidates/c1/b.jpg'))).toString(),'preview-b');
    await assert.rejects(()=>readdir(path.join(directory,'captures')),e=>e.code==='ENOENT');
    winner='a';
    await post({contract,candidates,stage:'best_of_three',reviewStorage:'selected_preview'});
    assert.deepEqual(await readdir(path.join(directory,'diagnostics/candidates/c1')),['a.jpg']);
  } finally {await new Promise(resolve=>server.close(resolve));await rm(directory,{recursive:true,force:true});}
});
test('ephemeral token REST payload uses the actual wire schema and no key is returned',async()=>{
  let body;
  const gateway=new GoogleGateway({GEMINI_API_KEY:'server-key'},async(_,options)=>{body=JSON.parse(options.body);return {ok:true,json:async()=>({name:'auth_tokens/temporary'})};});
  const response=await gateway.liveToken({mode:'capture',profiles:[]});
  assert.equal(body.bidiGenerateContentSetup.model,'models/gemini-3.8-live');
  assert.equal(body.liveConnectConstraints,undefined);assert.equal(body.fieldMask,'model,generationConfig.responseModalities');
  assert.equal(response.token,'auth_tokens/temporary');assert.equal(JSON.stringify(response).includes('server-key'),false);
  assert.equal(response.setup.tools[0].functionDeclarations[0].name,'set_capture_contract');
  const fast=await gateway.liveToken({mode:'capture',profiles:[],captureWorkflow:'three_qualified_then_best_one',captureIntervalSeconds:2});
  assert.match(fast.setup.systemInstruction.parts[0].text,/每张至少间隔两秒/);
  const previews=await gateway.liveToken({mode:'capture',profiles:[],captureWorkflow:'three_qualified_then_best_one',captureIntervalSeconds:2,captureOriginalStorage:'phone_only'});
  assert.match(previews.setup.systemInstruction.parts[0].text,/仅上传审核小图/);
  assert.doesNotMatch(previews.setup.systemInstruction.parts[0].text,/原图先上传/);
  const previous=await gateway.liveToken({mode:'capture',profiles:[],captureWorkflow:'three_qualified_then_best_one'});
  assert.match(previous.setup.systemInstruction.parts[0].text,/每张至少间隔五秒/);
});
test('private service pairs, enforces authentication, isolates backups and refuses path traversal',async()=>{
  const dataDir=await mkdtemp(path.join(tmpdir(),'family-photo-test-'));
  const gateway={describe:async()=>({result:{brief:'树',detail:'有树'},model:'test'})};
  const server=createApp({APP_ACCESS_TOKEN:'a-private-test-token',PAIRING_CODE:'pair-test',DATA_DIR:dataDir},gateway);
  await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
  const base='http://127.0.0.1:'+server.address().port;
  try{
    assert.equal((await fetch(base+'/health')).status,200);
    assert.equal((await fetch(base+'/family-photo/health')).status,200);
    assert.equal((await fetch(base+'/api/backups')).status,401);
    const post=body=>({method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)});
    assert.equal((await fetch(base+'/api/pair',post({code:'wrong'}))).status,401);
    const paired=await (await fetch(base+'/api/pair',post({code:'pair-test'}))).json();assert.equal(paired.token,'a-private-test-token');
    const headers={'Content-Type':'application/json',Authorization:'Bearer '+paired.token};
    const backup={version:1,deviceID:'test-device',date:'2026-11-14',profiles:[{id:'mom',name:'妈妈',samples:['YWJj']}],metadata:{photo1:{title:'生日'}}};
    assert.equal((await fetch(base+'/api/backup',{method:'PUT',headers,body:JSON.stringify(backup)})).status,200);
    assert.deepEqual(await (await fetch(base+'/api/backup/test-device',{headers})).json(),backup);
    assert.equal((await fetch(base+'/api/backup',{method:'PUT',headers,body:JSON.stringify({...backup,deviceID:'../../other-project'})})).status,400);
    const jpg=Buffer.from([255,216,255,217]).toString('base64');
    const result=await (await fetch(base+'/api/capture-save',{method:'POST',headers,body:JSON.stringify({id:'p1',contractID:'c1',image:jpg})})).json();
    assert.equal(result.saved,true);assert.equal(result.sha256.length,64);
    const emptyProfiles=await (await fetch(base+'/api/family-profiles',{headers})).json();
    assert.equal(emptyProfiles.unchanged,false);assert.deepEqual(emptyProfiles.profiles,[]);assert.equal(emptyProfiles.revision,'');
    assert.equal((await fetch(base+'/api/family-profiles',{method:'PUT',headers,body:JSON.stringify({profiles:[{id:'p1',name:'',samples:['YWJj']}]})})).status,400);
    const putProfiles=await (await fetch(base+'/api/family-profiles',{method:'PUT',headers,body:JSON.stringify({profiles:[{id:'u1',name:'示例成员甲',notes:'特征卡',samples:['YWJj']}]})})).json();
    assert.equal(putProfiles.saved,true);assert.equal(putProfiles.count,1);assert.ok(putProfiles.revision);
    const synced=await (await fetch(base+'/api/family-profiles',{headers})).json();
    assert.equal(synced.unchanged,false);assert.equal(synced.revision,putProfiles.revision);assert.equal(synced.profiles[0].name,'示例成员甲');
    const unchanged=await (await fetch(base+'/api/family-profiles?revision='+encodeURIComponent(putProfiles.revision),{headers})).json();
    assert.equal(unchanged.unchanged,true);assert.equal(unchanged.profiles,undefined);
  }finally{await new Promise(resolve=>server.close(resolve));await rm(dataDir,{recursive:true,force:true});}
});
