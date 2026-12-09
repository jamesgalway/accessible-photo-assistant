import { liveInstruction, liveTools, validateBestSelection, validateContract, validateSelection } from './contracts.mjs';

export class GoogleGateway {
  constructor(env=process.env, fetcher=fetch) {
    this.env=env; this.fetch=fetcher;
    this.primary=env.GOOGLE_PRIMARY_MODEL || 'gemini-4-hydrogen';
    this.fallback=env.GOOGLE_FALLBACK_MODEL || 'gemini-3.5-flash-lite';
    this.review=env.GOOGLE_REVIEW_MODEL || 'gemini-3.5-flash-lite';
    this.live=env.GOOGLE_LIVE_MODEL || 'gemini-3.8-live';
    this.base=env.GOOGLE_API_BASE || 'https://generativelanguage.googleapis.com/v1beta';
  }
  async request(path, body, signal, key=this.env.GEMINI_API_KEY) {
    if (!key) throw new Error('服务器尚未配置谷歌密钥。');
    const response=await this.fetch(this.base+path,{method:'POST',headers:{'Content-Type':'application/json','x-goog-api-key':key},body:JSON.stringify(body),signal});
    const data=await response.json();
    if(!response.ok) throw new Error('谷歌接口暂时不可用（'+response.status+'）。');
    return data;
  }
  async json(parts, validate=x=>x, signal, models=[this.primary,this.fallback], generation={}, key) {
    let last;const attempts=[];
    for (const model of [...new Set(models)]) {
      try {
        const result=await this.request('/models/'+model+':generateContent',{
          contents:[{role:'user',parts}],generationConfig:{responseMimeType:'application/json',...generation}
        },signal,key);
        const candidate=result.candidates?.[0];
        if(candidate?.finishReason && candidate.finishReason!=='STOP') throw new Error('模型没有完整返回本次结果。');
        const text=candidate?.content?.parts?.filter(x=>!x.thought).map(x=>x.text || '').join('');
        const value=JSON.parse(text);
        const validated=validate(value);attempts.push({model,ok:true});
        return {result:validated,model,fallback:model!==models[0],attempts,
          ...(generation.thinkingConfig?{thinkingLevel:generation.thinkingConfig.thinkingLevel}:{}),
          ...(result.usageMetadata?{usage:result.usageMetadata}:{})};
      } catch(error) { if(signal?.aborted) throw error; last=error;attempts.push({model,ok:false,error:error.message}); }
    }
    throw last;
  }
  image(base64) {
    if(typeof base64!=='string' || !base64 || !/^[A-Za-z0-9+/=\r\n]+$/.test(base64)) throw new Error('照片数据无效。');
    return {inlineData:{mimeType:'image/jpeg',data:base64}};
  }
  references(profiles=[]) {
    return profiles.flatMap(p => [{text:'家人档案 ID '+p.id+'，称呼 '+p.name+'。特征卡：'+(p.notes || '')+' 下列是该档案样板，不是待浏览照片：'},...(p.samples || []).map(x=>this.image(x))]);
  }
  async describe(input,signal) {
    const parts=[{text:'相册里经常出现家人以外的陌生人。请为中文视障用户描述最后一张待浏览照片。前面的图片和特征卡都是有标签的家人档案，只允许在这些档案内比对身份。对照片中每个人或动物，先检查特征卡里的排除特征，命中任意一条就是未确认人物；再把脸部或外形和样板逐项比对，确认是同一个人才用称呼；较像但有不确定时说“可能是某某”；陌生人绝不能硬套家人称呼。忽略衣服、妆容、背景。不要推断拍摄地点名称、关系、日期或照片外事件。返回JSON：{"brief":"一句简述；people里confirmed的人直接用称呼开头，likely的说可能是某某","detail":"包含人物位置、动作、衣着、环境、可见文字的详细描述","people":[{"profileID":"已录入ID或空字符串","name":"称呼或未确认人物","certainty":"confirmed或likely或unknown"}]}。'},...this.references(input.profiles),{text:'以下才是待浏览的照片。'},this.image(input.image)];
    if(input.videoPoster)parts[0].text+=' 最后一张是视频封面静帧，只描述该帧可见画面，不能据此推断整段视频的过程、声音或动作变化。';
    if(input.quickDescription) parts[0].text+=' 本次为手机相册快速听读，detail用简洁中文说明主要对象、位置、动作和环境，约100至180字；只写看清的内容，不用空泛开场。';
    const validate=x=>{if(typeof x?.brief!=='string'||!x.brief.trim()||typeof x.detail!=='string'||!x.detail.trim())throw new Error('描述结果不完整。');return x;};
    if(!input.quickDescription)return this.json(parts,validate,signal);
    const primary=this.env.GEMINI_API_KEY;
    const backups=[...new Set((this.env.ALBUM_GOOGLE_BACKUP_KEYS || '').split(',').map(key=>key.trim()).filter(key=>key&&key!==primary))].slice(0,2);
    const keys=(input.directFailed ? [...backups,primary] : [primary,...backups]).filter(Boolean);
    if(!keys.length)throw new Error('服务器尚未配置谷歌密钥。');
    const generation={thinkingConfig:{thinkingLevel:'MINIMAL',includeThoughts:false}};
    let lastError;
    for(const [index,key] of keys.entries()){
      signal?.throwIfAborted();
      const deadline=AbortSignal.timeout(3500);
      try {
        const result=await this.json(parts,validate,signal?AbortSignal.any([signal,deadline]):deadline,[this.fallback],generation,key);
        return {...result, fallback:input.directFailed===true||index>0, descriptionAttemptCount:index+1};
      } catch(error) { signal?.throwIfAborted();lastError=error; }
    }
    throw lastError;
  }
  async assess(input,signal) {
    const contract=validateContract(input.contract);
    if(!Array.isArray(input.candidates)||!input.candidates.length||new Set(input.candidates.map(x=>x.id)).size!==input.candidates.length)throw new Error('候选照片为空或编号重复。');
    const parts=[{text:'你为视障用户筛选真实成片。严格按同一份拍摄合同逐张检查，先满足用户诉求，再比较清晰度、遮挡、光线和构图。不添加合同没有要求的全身、居中、固定角度或完美四角标准，不把原物褪色等同于失焦。人物档案只作有样板的身份比对。逐张返回JSON：{"checks":[{"id":"原候选ID","pass":true,"score":0.9,"reason":"具体依据"}]}。score为0至1的相对质量分数；没有合格照片就全部pass=false，不硬选。拍摄合同：'+JSON.stringify(contract)},...this.references(input.profiles)];
    parts[0].text+=' 排序先比较合同贴合程度，再比较清晰、遮挡、光线等实际成片效果，score是这一优先顺序的综合分；不因某张更亮但偏离拍摄对象就选它。';
    if(input.stage==='best_of_three'){
      if(input.candidates.length!==3)throw new Error('最终三选一必须恰好有三张候选。');
      parts[0].text+=' 本轮是三张合格照片的最终比较。按原合同选一张作为本组唯一手机相册成片。只返回JSON：{"selected":"原候选ID"}。不需要逐张结论、分数或理由。';
    }
    for(const p of input.candidates) parts.push({text:'候选ID：'+p.id},this.image(p.image));
    const validate=input.stage==='best_of_three'
      ? x=>validateBestSelection(x,input.candidates)
      : x=>({checks:x.checks,selected:validateSelection(x,input.candidates)});
    return this.json(parts,validate,signal,[this.review],{
      thinkingConfig:{thinkingLevel:input.stage==='best_of_three'?'MEDIUM':'LOW',includeThoughts:false}
    });
  }
  async liveToken(input,signal) {
    const mode=input.mode==='capture'?'capture':'album';
    // Raw REST uses the wire fields produced by the Google SDK transformer,
    // not its public JavaScript option name liveConnectConstraints.
    const token=await this.request('/auth_tokens',{uses:1,expireTime:new Date(Date.now()+60*60*1000).toISOString(),newSessionExpireTime:new Date(Date.now()+60*1000).toISOString(),
      bidiGenerateContentSetup:{model:'models/'+this.live,generationConfig:{responseModalities:['AUDIO']}},fieldMask:'model,generationConfig.responseModalities'},signal);
    if(!token.name) throw new Error('没有取得Live临时凭证。');
    const interval=input.captureIntervalSeconds===2?'两秒':'五秒';
    const storage=input.captureOriginalStorage==='phone_only'?'仅上传审核小图，完整原图留在手机；保存成功后清理临时照片':'候选原图先上传';
    const workflow=input.captureWorkflow==='three_qualified_then_best_one'&&mode==='capture'
      ? '\n本次拍摄流程：每张至少间隔'+interval+'，'+storage+'，Lite审核；筛够三张合格照片就停止拍摄，最后三选一，仅保存最佳一张到手机相册。targetCount=3表示合格候选目标，saveCount=1表示相册保存目标。不要说保存三张；合格进度和最终保存只按应用真实事件。' : '';
    return {token:token.name,model:this.live,setup:{model:'models/'+this.live,
      generationConfig:{responseModalities:['AUDIO']},systemInstruction:{parts:[{text:liveInstruction(mode,input.profiles || [],input.guidanceByApp === true)+workflow}]},
      inputAudioTranscription:{},outputAudioTranscription:{},
      contextWindowCompression:{slidingWindow:{}},...(mode==='capture'?{tools:[{functionDeclarations:liveTools}]}:{})}};
  }
}
