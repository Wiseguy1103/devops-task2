const test = require('node:test');
const assert = require('node:assert');
const { createApp } = require('../src/app');

async function get(app, path) {
  const server = app.listen(0);
  try {
    const res = await fetch(`http://127.0.0.1:${server.address().port}${path}`);
    return { status: res.status, body: await res.json() };
  } finally {
    server.close();
  }
}

const goodDb = { query: async () => ({ rows: [{ time: 'now' }] }) };
const badDb = { query: async () => { throw new Error('down'); } };
const cache = { incr: async () => 1 };

test('health returns ok', async () => {
  const res = await get(createApp(goodDb, cache), '/health');
  assert.strictEqual(res.status, 200);
  assert.strictEqual(res.body.status, 'ok');
});

test('status reports a connected database', async () => {
  const res = await get(createApp(goodDb, cache), '/status');
  assert.strictEqual(res.body.database, 'connected');
  assert.strictEqual(res.body.visits, 1);
});

test('status returns 503 when the database is down', async () => {
  const res = await get(createApp(badDb, cache), '/status');
  assert.strictEqual(res.status, 503);
});
