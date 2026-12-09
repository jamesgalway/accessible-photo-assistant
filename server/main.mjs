import http from 'node:http';
import { timingSafeEqual,createHash,randomUUID } from 'node:crypto';
import { mkdir,readFile,writeFile,rename,readdir,unlink } from 'node:fs/promises';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { GoogleGateway } from './google.mjs';
import { validateContract } from './contracts.mjs';

const equal=(a,b)=>{const x=Buffer.from(a || ''),y=Buffer.from(b || '');return x.length>0&&x.length===y.length&&timingSafeEqual(x,y);};
const safeID=x=>typeof x==='string'&&/^[A-Za-z0-9_-]+$/.test(x);
export function createApp(env=process.env,gateway=new GoogleGateway(env)) {
  const directory=path.resolve(env.DATA_DIR || './data');
  const maxBody=Number(env.MAX_BODY_BYTES || 64*1024*1024);
  async function jsonBody(req,limit=maxBody){const chunks=[];let size=0;for await(const part of req){size+=part.length;if(size>limit){const error=new Error('请求内容过大。');error.status=413;throw error;}chunks.push(part);}return JSON.parse(Buffer.concat(chunks).toString('utf8') || '{}');}
  async function atomic(file,body){await mkdir(path.dirname(file),{recursive:true,mode:0o700});const tmp=file+'.tmp';await writeFile(tmp,body,{mode:0o600});await rename(tmp,file);}
  async function diagnostic(value){await atomic(path.join(directory,'diagnostics',value.sessionID,value.id+'.json'),JSON.stringify(value));}
  const server=http.createServer(async(req,res)=>{
    const url=new URL(req.url,'http://localhost');
    const route=url.pathname.replace(/^\/family-photo(?=\/|$)/,'');
    res.setHeader('Content-Type','application/json; charset=utf-8');res.setHeader('Cache-Control','no-store');res.setHeader('X-Content-Type-Options','nosniff');
    const reply=(status,data)=>{res.writeHead(status);res.end(JSON.stringify(data));};
    try {
      if(req.method==='GET'&&route==='/health')return reply(200,{ok:true,service:'family-photo-assistant',version:'0.1.0'});
      if(req.method==='POST'&&route==='/api/pair'){
        const input=await jsonBody(req,4096);
        if(!equal(input.code,env.PAIRING_CODE)||!env.APP_ACCESS_TOKEN)return reply(401,{error:'连接码不正确。'});
        return reply(200,{token:env.APP_ACCESS_TOKEN});
      }
      if(!equal(req.headers.authorization,'Bearer '+env.APP_ACCESS_TOKEN)||!env.APP_ACCESS_TOKEN)return reply(401,{error:'请先连接家庭服务器。'});
      const controller=new AbortController();res.on('close',()=>{if(!res.writableEnded)controller.abort();});
      if(req.method==='GET'&&route==='/api/direct-google-config')return reply(200,{
        apiKey:env.GEMINI_API_KEY || '',
        apiBase:(env.GOOGLE_API_BASE || 'https://generativelanguage.googleapis.com/v1beta').replace(/\/$/,''),
        model:env.GOOGLE_FALLBACK_MODEL || 'gemini-3.5-flash-lite',
        thinkingLevel:'MINIMAL'
      });
      if(req.method==='POST'&&route==='/api/describe')return reply(200,await gateway.describe(await jsonBody(req),controller.signal));
      if(req.method==='POST'&&route==='/api/candidate-upload'){
        const input=await jsonBody(req);
        if(!safeID(input.id)||!safeID(input.contract?.id))return reply(400,{error:'候选原图归属无效。'});
        const contract=validateContract(input.contract),image=Buffer.from(input.image || '','base64');
        if(image.length<4||image[0]!==255||image[1]!==216)return reply(400,{error:'候选原图无效。'});
        const sha256=createHash('sha256').update(image).digest('hex');
        const folder=path.join(directory,'candidates',contract.id),file=path.join(folder,input.id+'.jpg');
        const receipt={id:input.id,contractID:contract.id,contract,sha256,bytes:image.length,uploadedAt:new Date().toISOString()};
        let existing;try{existing=JSON.parse(await readFile(path.join(folder,input.id+'.json'),'utf8'));}catch(error){if(error.code!=='ENOENT')throw error;}
        if(existing&&existing.sha256!==sha256)return reply(409,{error:'相同候选编号对应的原图不一致。'});
        if(!existing){await atomic(file,image);await atomic(path.join(folder,input.id+'.json'),JSON.stringify(receipt));}
        return reply(200,{uploaded:true,...(existing||receipt)});
      }
      if(req.method==='POST'&&route==='/api/assess'){
        const input=await jsonBody(req),id=randomUUID(),sessionID='assess-'+id;
        const selectedPreviewOnly=input.reviewStorage==='selected_preview';
        const evidence={id,sessionID,time:new Date().toISOString(),event:'candidate_assessment',stage:input.stage || 'legacy',reviewStorage:input.reviewStorage || 'all_previews',contract:input.contract,candidates:[]};
        if(!safeID(input.contract?.id)||!Array.isArray(input.candidates)||input.candidates.some(x=>!safeID(x.id)))return reply(400,{error:'候选照片归属无效。'});
        for(const p of input.candidates){
          if(input.requireOriginals){
            let stored;try{stored=JSON.parse(await readFile(path.join(directory,'candidates',input.contract.id,p.id+'.json'),'utf8'));}catch(error){if(error.code!=='ENOENT')throw error;}
            if(!stored||stored.sha256!==p.originalSHA256)return reply(409,{error:'候选原图尚未上传并校验，未送交审核。'});
          }
          const image=Buffer.from(p.image || '','base64');
          evidence.candidates.push({id:p.id,bytes:image.length,modelImageSHA256:createHash('sha256').update(image).digest('hex'),originalSHA256:p.originalSHA256});
          if(!selectedPreviewOnly)await atomic(path.join(directory,'diagnostics','candidates',input.contract.id,p.id+'.jpg'),image);
        }
        try {
          const result=await gateway.assess(input,controller.signal);
          if(selectedPreviewOnly&&input.stage==='best_of_three'){
            const chosen=input.candidates.find(p=>p.id===result.result?.selected?.[0]?.id);
            if(chosen){
              const folder=path.join(directory,'diagnostics','candidates',input.contract.id);
              await atomic(path.join(folder,chosen.id+'.jpg'),Buffer.from(chosen.image,'base64'));
              for(const file of await readdir(folder,{withFileTypes:true})){
                if(file.isFile()&&file.name.endsWith('.jpg')&&file.name!==chosen.id+'.jpg')await unlink(path.join(folder,file.name));
              }
            }
          }
          evidence.result=result;await diagnostic(evidence);
          return reply(200,{...result,assessmentID:id});
        } catch(error){evidence.error=error.message;await diagnostic(evidence);throw error;}
      }
      if(req.method==='POST'&&route==='/api/live-token')return reply(200,await gateway.liveToken(await jsonBody(req),controller.signal));
      if(req.method==='POST'&&route==='/api/events'){
        const input=await jsonBody(req);
        if(!safeID(input.sessionID)||!safeID(input.id)||typeof input.event!=='string'||!input.details||typeof input.details!=='object')return reply(400,{error:'诊断记录格式无效。'});
        await diagnostic({id:input.id,sessionID:input.sessionID,event:input.event,time:input.time,receivedAt:new Date().toISOString(),details:input.details});
        return reply(200,{saved:true});
      }
      if(req.method==='GET'&&route==='/api/family-profiles'){
        const file=path.join(directory,'family-profiles.json');
        let stored;try{stored=JSON.parse(await readFile(file,'utf8'));}catch(error){if(error.code!=='ENOENT')throw error;}
        const revision=stored?.revision || '';
        const clientRevision=url.searchParams.get('revision') || '';
        if(clientRevision&&clientRevision===revision)return reply(200,{unchanged:true,revision,updatedAt:stored?.updatedAt || null});
        return reply(200,{unchanged:false,revision,updatedAt:stored?.updatedAt || null,profiles:stored?.profiles || []});
      }
      if(req.method==='PUT'&&route==='/api/family-profiles'){
        const input=await jsonBody(req);
        if(!Array.isArray(input.profiles))return reply(400,{error:'家人档案格式不正确。'});
        const seen=new Set();const cleaned=[];
        for(const p of input.profiles){
          if(!p||typeof p.id!=='string'||!p.id.trim()||seen.has(p.id)||typeof p.name!=='string'||!p.name.trim()||!Array.isArray(p.samples)||!p.samples.length||p.samples.some(s=>typeof s!=='string'||!s.length))return reply(400,{error:'家人档案的编号、称呼或样板不完整。'});
          seen.add(p.id);
          cleaned.push({id:p.id.trim(),name:p.name.trim(),notes:typeof p.notes==='string'?p.notes:'',samples:p.samples});
        }
        const revision=createHash('sha256').update(JSON.stringify(cleaned)).digest('hex').slice(0,16);
        const doc={version:1,revision,updatedAt:new Date().toISOString(),profiles:cleaned};
        await atomic(path.join(directory,'family-profiles.json'),Buffer.from(JSON.stringify(doc),'utf8'));
        return reply(200,{saved:true,revision,count:cleaned.length});
      }
      if(req.method==='PUT'&&route==='/api/backup'){
        const data=await jsonBody(req);if(!safeID(data.deviceID)||data.version!==1)return reply(400,{error:'备份格式不正确。'});
        const raw=Buffer.from(JSON.stringify(data),'utf8');await atomic(path.join(directory,'backups',data.deviceID+'.json'),raw);
        return reply(200,{saved:true,bytes:raw.length,sha256:createHash('sha256').update(raw).digest('hex')});
      }
      if(req.method==='GET'&&route==='/api/backups'){
        await mkdir(path.join(directory,'backups'),{recursive:true,mode:0o700});
        const files=await readdir(path.join(directory,'backups'));const rows=[];
        for(const file of files.filter(x=>x.endsWith('.json'))){const b=JSON.parse(await readFile(path.join(directory,'backups',file),'utf8'));rows.push({deviceID:b.deviceID,date:b.date,photoCount:Object.keys(b.metadata || {}).length,profileCount:(b.profiles || []).length});}
        return reply(200,{backups:rows});
      }
      if(req.method==='GET'&&route.startsWith('/api/backup/')){
        const id=route.slice('/api/backup/'.length);if(!safeID(id))return reply(400,{error:'备份编号无效。'});
        return reply(200,JSON.parse(await readFile(path.join(directory,'backups',id+'.json'),'utf8')));
      }
      if(req.method==='POST'&&route==='/api/capture-save'){
        const input=await jsonBody(req);if(!safeID(input.id)||!safeID(input.contractID))return reply(400,{error:'拍摄归属无效。'});
        const image=input.candidateUploaded ? await readFile(path.join(directory,'candidates',input.contractID,input.id+'.jpg')) : Buffer.from(input.image || '','base64');
        if(image.length<4||image[0]!==255||image[1]!==216)return reply(400,{error:'原照片无效。'});
        const hash=createHash('sha256').update(image).digest('hex');
        await atomic(path.join(directory,'captures',input.contractID,input.id+'.jpg'),image);
        return reply(200,{saved:true,sha256:hash,id:input.id});
      }
      return reply(404,{error:'没有这个接口。'});
    } catch(error){if(res.writableEnded)return;reply(error.status || (error instanceof SyntaxError?400:(error.code==='ENOENT'?404:502)),{error:error instanceof SyntaxError?'请求不是有效的JSON。':(error.message || '暂时无法完成，请重试。')});}
  });
  return server;
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
  const app=createApp();app.listen(Number(process.env.PORT || 8794),process.env.HOST || '127.0.0.1',()=>console.log('family-photo-assistant ready'));
}
