const fs = require('node:fs');
const { Pool } = require('pg');
const { createClient } = require('redis');
const { createApp } = require('./app');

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

async function main() {
  await cache.connect();
  const app = createApp(db, cache);
  const server = app.listen(Number(process.env.PORT) || 3000);
  process.on('SIGTERM', () => server.close(() => process.exit(0)));
}
main();
