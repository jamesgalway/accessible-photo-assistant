import { test } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { createApp } from '../server/main.mjs';
import { loadManifest, uploadProfiles } from '../tools/upload-family-profiles.mjs';

test('upload-family-profiles loads local JPEG samples and syncs cleanly with server', async () => {
  const workDir = await mkdtemp(path.join(tmpdir(), 'family-profiles-cli-'));
  const dataDir = await mkdtemp(path.join(tmpdir(), 'family-profiles-data-'));
  const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0xff, 0xd9]);
  const server = createApp({ APP_ACCESS_TOKEN: 'upload-test-token', DATA_DIR: dataDir }, {});
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = 'http://127.0.0.1:' + server.address().port;
  try {
    await writeFile(path.join(workDir, 'member-a-1.jpg'), jpeg);
    await writeFile(path.join(workDir, 'not-a-jpg.txt'), 'plain text');
    const manifestPath = path.join(workDir, 'manifest.json');
    await writeFile(
      manifestPath,
      JSON.stringify({
        profiles: [
          {
            id: 'member-a',
            name: '示例成员甲',
            notes: '正面与侧脸样板，仅用于测试。',
            sampleFiles: ['member-a-1.jpg'],
          },
        ],
      }),
      'utf8',
    );
    const profiles = await loadManifest(manifestPath);
    assert.equal(profiles.length, 1);
    assert.equal(profiles[0].samples[0], jpeg.toString('base64'));

    const uploaded = await uploadProfiles({
      serverUrl: base,
      token: 'upload-test-token',
      profiles,
    });
    assert.equal(uploaded.saved, true);
    assert.equal(uploaded.count, 1);
    assert.ok(uploaded.revision);

    const fetched = await (
      await fetch(base + '/api/family-profiles', {
        headers: { Authorization: 'Bearer upload-test-token' },
      })
    ).json();
    assert.equal(fetched.unchanged, false);
    assert.equal(fetched.profiles.length, 1);
    assert.equal(fetched.profiles[0].name, '示例成员甲');

    const badManifest = path.join(workDir, 'bad-manifest.json');
    await writeFile(
      badManifest,
      JSON.stringify({ profiles: [{ id: 'bad', name: '无效样例', sampleFiles: ['not-a-jpg.txt'] }] }),
      'utf8',
    );
    await assert.rejects(() => loadManifest(badManifest), /JPEG/);
  } finally {
    await new Promise((resolve) => server.close(resolve));
    await rm(workDir, { recursive: true, force: true });
    await rm(dataDir, { recursive: true, force: true });
  }
});
