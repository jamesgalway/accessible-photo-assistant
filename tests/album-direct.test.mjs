import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../server/main.mjs';
import { GoogleGateway } from '../server/google.mjs';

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

test('album server fallback uses Lite with minimum thinking',async()=>{
  const calls=[];
  const gateway=new GoogleGateway({GEMINI_API_KEY:'test'},async(url,options)=>{
    calls.push({url,body:JSON.parse(options.body)});
    return {ok:true,json:async()=>({candidates:[{finishReason:'STOP',content:{parts:[{text:'{"brief":"白色遥控器","detail":"白色遥控器横放在柜面上。"}'}]}}]})};
  });
  const result=await gateway.describe({image:'YWJj',profiles:[],quickDescription:true});
  assert.equal(calls.length,1);
  assert.match(calls[0].url,/gemini-3.5-flash-lite/);
  assert.deepEqual(calls[0].body.generationConfig.thinkingConfig,{thinkingLevel:'MINIMAL',includeThoughts:false});
  assert.equal(result.thinkingLevel,'MINIMAL');
});

test('album relay prefers backup keys after a phone-direct failure and skips empty answers',async()=>{
  const calls=[];
  const gateway=new GoogleGateway({GEMINI_API_KEY:'main',ALBUM_GOOGLE_BACKUP_KEYS:'main, spare-1, spare-1, spare-2, unused'},async(_,options)=>{
    const key=options.headers['x-goog-api-key'];calls.push(key);
    const answer=key==='spare-2'?' {"brief":"红色圆形","detail":"白底中间有一个红色圆形。"} ':'';
    return {ok:true,json:async()=>({candidates:[{finishReason:'STOP',content:{parts:[{text:answer}]}}]})};
  });
  const result=await gateway.describe({image:'YWJj',quickDescription:true,directFailed:true});
  assert.deepEqual(calls,['spare-1','spare-2']);
  assert.equal(result.descriptionAttemptCount,2);
  assert.equal(result.fallback,true);
});

test('a newer focus cancels further album relay attempts',async()=>{
  const controller=new AbortController();const calls=[];
  const gateway=new GoogleGateway({GEMINI_API_KEY:'main',ALBUM_GOOGLE_BACKUP_KEYS:'spare-1,spare-2'},async(_,options)=>{
    calls.push(options.headers['x-goog-api-key']);controller.abort();options.signal.throwIfAborted();
  });
  await assert.rejects(gateway.describe({image:'YWJj',quickDescription:true},controller.signal),{name:'AbortError'});
  assert.deepEqual(calls,['main']);
});
