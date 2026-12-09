export function validateContract(value) {
  if (!value || typeof value.subject !== 'string' || !value.subject.trim()) throw new Error('请先说明主要拍什么。');
  if (!Array.isArray(value.requirements) || !value.requirements.length || value.requirements.some(x => typeof x !== 'string' || !x.trim())) throw new Error('拍摄合同缺少具体要求。');
  return { id: value.id, subject: value.subject.trim(), requirements: value.requirements,
    trigger: typeof value.trigger === 'string' ? value.trigger : '主体入镜且拍摄清楚时', targetCount: 3 };
}

export function validateSelection(result, candidates) {
  if (!Array.isArray(result?.checks)) throw new Error('验图没有返回逐张结论。');
  const ids = new Set(candidates.map(p => p.id));
  const checks = result.checks;
  if (checks.length !== ids.size || new Set(checks.map(x => x.id)).size !== ids.size || checks.some(x => !ids.has(x.id) || typeof x.pass !== 'boolean' || !Number.isFinite(x.score))) throw new Error('验图结论与实际候选不对应。');
  return checks.filter(x => x.pass).sort((a,b) => b.score-a.score);
}

export function validateBestSelection(result, candidates) {
  const ids = new Set(candidates.map(p => p.id));
  const raw = result?.selected ?? result?.winner ?? result?.candidateID ?? result?.id;
  const first = Array.isArray(raw) ? raw[0] : raw;
  const id = typeof first === 'string' ? first : first?.id ?? first?.candidateID;
  if (typeof id !== 'string' || !ids.has(id)) throw new Error('最终比较没有返回三张候选中的照片编号。');
  return {checks:[],selected:[{id,pass:true,score:1,reason:''}]};
}

export const liveTools = [
  { name: 'set_capture_contract', description: '仅当拍摄模式下用户提出或明确修改拍摄诉求时调用，提交这次拍摄合同。普通问答不得调用。必须等工具接受后才确认。', parameters: { type: 'OBJECT', properties: {
    subject: { type:'STRING', description:'本次主要拍摄对象，忠实保留用户要求' },
    requirements: { type:'ARRAY', items:{type:'STRING'}, description:'忠实于用户诉求的最少充分标准。未要求全身、看镜头、居中、笑脸、固定姿势时不得擅自添加。不同对象分别定义必需范围，不照搬纸页四角规则。' },
    trigger: { type:'STRING', description:'只概括requirements中的可拍条件，不能暗中增加新限制。未要求全身时不要写成整个对象完整入镜；可写主体入镜且基本清楚。' }
  }, required:['subject','requirements','trigger'] } },
  { name:'report_capture_observation', description:'只负责最新画面的取景引导。ready仅表示引导观察意见，应用的独立拍摄判断才触发高清快门。不能宣称已经拍摄或保存。', parameters: { type:'OBJECT', properties: {
    contractID:{type:'STRING'}, frameID:{type:'STRING',description:'逐字复制本次FRAME之后的完整UUID。只能引用这一帧，不能编造JPEG文件名，也不能复用上一次编号。'}, ready:{type:'BOOLEAN'},
    position:{type:'STRING',enum:['left','right','top','bottom','center','unknown'],description:'主体在这张未镜像后摄画面中的位置'},
    issue:{type:'STRING',enum:['aim','clipped','not_visible','dark','hold','other'],description:'本次需要处理的问题；不强求居中，只有更合乎合同的角度才使用aim'},
    missingEdges:{type:'ARRAY',items:{type:'STRING',enum:['left','right','top','bottom']},description:'合同要求的主体范围实际超出画面的方向；只是靠近边缘不能当成裁切'},
    guidance:{type:'STRING',description:'按慧眼方式：当前看到的主体及画面位置或缺少部分，然后只给一个具体手机动作。方向相对于用户；主体偏画面右侧需把手机镜头向右转，位于上侧需向上抬镜头，过近裁切才后移。示例只作动作格式，不得照抄物体或猜距离。禁止只说调整角度、对准一点、再靠近、现在还不够而不说方向与原因；无法判断方向要明说并给一次缓慢扫描动作。只要达到合同要求就ready=true并说保持，不为轻度偏暗或没有精确居中而增加限制。应用统一播报时不要再口头复述；其他模式以本次语音规则为准。'}
  }, required:['contractID','frameID','ready','position','issue','missingEdges','guidance'] } }
];

export function liveInstruction(mode, profiles, guidanceByApp = false) {
  const common = '你是中文视障相册助手。说话简短自然，方向以用户左右为准，方向不可靠时如实说不确定。人物身份只在用户提供且有样板对应的家庭档案中比对，样板是参考资料，不是当前镜头；未录入或把握不足必须明确说明。只描述实际可见内容，不编回忆。用户插话时允许追问和纠正。';
  const people = profiles.map(p => ({id:p.id,name:p.name,notes:p.notes || ''}));
  const speechRule = guidanceByApp && mode === 'capture' ? '\n本次取景动作由应用语音统一播报：FRAME观察只调用report_capture_observation并填写结构化位置与guidance，不要口头重复取景指令。应用会根据位置校正方向再播报。用户主动问答、诉求确认仍可自然说话。report工具返回后保持安静等下一幅画面；不要自己判断保存完成。' : '';
  return common + '\n家庭档案索引：'+JSON.stringify(people)+'\n' + (mode==='album'
    ? '当前是实体相册连续浏览。看到新照片或新人物时自动简短介绍谁在何处及主要场景；同一画面轻微抖动不反复讲。应用提供新画面提示时根据最新镜头回答，不把旧照片的身份沿用到新照片。用户不需要拍照或按快门。看不清时一次给一个调整。'
    : '当前是自动拍摄辅助，沿慧眼引导模式。先请用户说主要拍什么，已有诉求就提交set_capture_contract；用户明确修改才换合同。简单说拍狗时，用可辨认的狗为主体、用户要的范围入镜、基本清楚且无严重遮挡作为标准；不默认强求全身、正脸、看镜头、居中或特定动作。人、动物、风景、纸页按各自诉求定义范围，不能通用套整张纸的四边门槛。按应用确认的同一合同实时引导。每次收到FRAME提示，结合该附图调用report_capture_observation，填写对应frameID与contractID。guidance必须先给当前画面的依据，例如主体在左/右/上/下、缺少哪一部分或太暗，再给一次明确动作：镜头向哪边转、上抬/下压、手机后移或保持；先解决主体入镜，再处理清晰、光线。位置以该画面为准，不凭上一帧猜；不编精确距离。看不见目标且方向不明就明确说明，然后引导一次小范围扫描，不只让用户自己对准。太暗可建议打开界面的补光灯。同一动作没有新依据不频繁重复。先给一个能执行的动作，等下一幅新画面反馈，不一口气连串指挥。普通提问不重建合同。不要因为调整手机生成新合同。Live交互、高清快门和静态验图分别进行，不能把待筛选说成画面不合格，不要求用户等模型说完才拍。不得自行宣布已拍、已保存、拍够三张或停止；成功进度由应用真实保存事件通知。') + speechRule;
}
