const fs = require('node:fs');
const express = require('express');
const { Pool } = require('pg');
const { createClient } = require('redis');

const password = fs.readFileSync(process.env.DB_PASSWORD_FILE, 'utf8').trim();

const db = new Pool({
  host: process.env.DB_HOST,
  user: process.env.DB_USER,
  database: process.env.DB_NAME,
  password,
});
db.on('error', (err) => console.error('db:', err.message));

const cache = createClient({ url: process.env.REDIS_URL });
cache.on('error', (err) => console.error('redis:', err.message));

const app = express();

app.get('/health', (req, res) => res.json({ status: 'ok' }));

app.get('/status', async (req, res) => {
  try {
    const { rows } = await db.query('SELECT now() AS time');
    const visits = await cache.incr('visits');
    res.json({ database: 'connected', time: rows[0].time, visits });
  } catch (err) {
    console.error(err.message);
    res.status(503).json({ error: 'dependency unavailable' });
  }
});

async function main() {
  await cache.connect();
  const server = app.listen(Number(process.env.PORT) || 3000);
  process.on('SIGTERM', () => server.close(() => process.exit(0)));
}
main();
