import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

export async function loadManifest(manifestPath) {
  const absolute = path.resolve(manifestPath);
  const baseDir = path.dirname(absolute);
  const raw = JSON.parse(await readFile(absolute, 'utf8'));
  const entries = Array.isArray(raw) ? raw : raw.profiles;
  if (!Array.isArray(entries) || entries.length === 0) {
    throw new Error('清单文件里没有找到有效的 profiles 数组。');
  }
  const seen = new Set();
  const profiles = [];
  for (const item of entries) {
    const id = typeof item?.id === 'string' ? item.id.trim() : '';
    const name = typeof item?.name === 'string' ? item.name.trim() : '';
    const notes = typeof item?.notes === 'string' ? item.notes.trim() : '';
    if (!id || seen.has(id)) throw new Error(`档案 id 无效或重复：${id || '(空)'}`);
    if (!name) throw new Error(`档案 ${id} 缺少 name（称呼）。`);
    seen.add(id);

    const sampleFiles = Array.isArray(item?.sampleFiles) ? item.sampleFiles : [];
    const inlineSamples = Array.isArray(item?.samples) ? item.samples : [];
    const samples = [...inlineSamples];

    for (const rel of sampleFiles) {
      if (typeof rel !== 'string' || !rel.trim()) {
        throw new Error(`档案 ${id} 包含无效的 sampleFiles 路径。`);
      }
      const imgPath = path.resolve(baseDir, rel);
      const bytes = await readFile(imgPath);
      if (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8) {
        throw new Error(`样板图片不是有效的 JPEG 文件：${imgPath}`);
      }
      samples.push(bytes.toString('base64'));
    }

    if (samples.length === 0) {
      throw new Error(`档案 ${id}（${name}）至少需要一张 JPEG 样板照片。`);
    }
    profiles.push({ id, name, notes, samples });
  }
  return profiles;
}

export async function uploadProfiles({ serverUrl, token, profiles, fetcher = fetch }) {
  if (!serverUrl || !/^https?:\/\//i.test(serverUrl)) {
    throw new Error('请通过 --server 或 SERVER_URL 指定有效的服务器地址（以 http:// 或 https:// 开头）。');
  }
  if (!token) {
    throw new Error('请通过 --token 或 APP_ACCESS_TOKEN 指定服务端访问令牌。');
  }
  const endpoint = serverUrl.replace(/\/+$/, '') + '/api/family-profiles';
  const response = await fetcher(endpoint, {
    method: 'PUT',
    headers: {
      'Content-Type': 'application/json',
      Authorization: 'Bearer ' + token,
    },
    body: JSON.stringify({ profiles }),
  });
  const text = await response.text();
  let payload;
  try {
    payload = JSON.parse(text);
  } catch {
    payload = { raw: text };
  }
  if (!response.ok) {
    throw new Error(`上传失败（HTTP ${response.status}）：${payload?.error || text}`);
  }
  return payload;
}

function parseArgs(argv) {
  const args = { manifest: '', server: process.env.SERVER_URL || '', token: process.env.APP_ACCESS_TOKEN || '', dryRun: false };
  for (let i = 0; i < argv.length; i += 1) {
    const flag = argv[i];
    if (flag === '--manifest' || flag === '-m') args.manifest = argv[++i] || '';
    else if (flag === '--server' || flag === '-s') args.server = argv[++i] || '';
    else if (flag === '--token' || flag === '-t') args.token = argv[++i] || '';
    else if (flag === '--dry-run') args.dryRun = true;
    else if (flag === '--help' || flag === '-h') args.help = true;
  }
  return args;
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.help || !args.manifest) {
    console.log(
      '用法：\n' +
      '  node tools/upload-family-profiles.mjs --manifest ./my-profiles/manifest.json --server https://your-domain/family-photo --token YOUR_APP_ACCESS_TOKEN\n' +
      '  node tools/upload-family-profiles.mjs --manifest ./my-profiles/manifest.json --dry-run\n\n' +
      '也可通过环境变量 SERVER_URL 和 APP_ACCESS_TOKEN 提供服务器地址与令牌。'
    );
    process.exit(args.help ? 0 : 1);
  }
  const profiles = await loadManifest(args.manifest);
  const summary = profiles.map((p) => `${p.name}（${p.id}，${p.samples.length}张样板）`).join('；');
  if (args.dryRun) {
    console.log(`校验通过（未上传）：共 ${profiles.length} 份档案 -> ${summary}`);
    return;
  }
  const result = await uploadProfiles({ serverUrl: args.server, token: args.token, profiles });
  console.log(`上传成功：共 ${result.count} 份档案，revision=${result.revision} -> ${summary}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    console.error(error.message || error);
    process.exit(1);
  });
}
