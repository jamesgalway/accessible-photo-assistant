import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../server/main.mjs';

test('oversized or malformed requests are rejected without crashing the service', async () => {
  const server = createApp({ APP_ACCESS_TOKEN: 'limit-token', PAIRING_CODE: 'pair-code', MAX_BODY_BYTES: '2048' }, {});
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = 'http://127.0.0.1:' + server.address().port;
  const headers = { 'Content-Type': 'application/json' };
  try {
    const hugePair = await fetch(base + '/api/pair', { method: 'POST', headers, body: JSON.stringify({ code: 'x'.repeat(8000) }) });
    assert.equal(hugePair.status, 413);
    const badJson = await fetch(base + '/api/pair', { method: 'POST', headers, body: '{not json' });
    assert.equal(badJson.status, 400);
    const hugeUpload = await fetch(base + '/api/family-profiles', {
      method: 'PUT',
      headers: { ...headers, Authorization: 'Bearer limit-token' },
      body: JSON.stringify({ profiles: [{ id: 'a', name: 'b', samples: ['y'.repeat(4000)] }] }),
    });
    assert.equal(hugeUpload.status, 413);
    const paired = await fetch(base + '/api/pair', { method: 'POST', headers, body: JSON.stringify({ code: 'pair-code' }) });
    assert.equal(paired.status, 200);
    assert.equal((await fetch(base + '/health')).status, 200);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
});
