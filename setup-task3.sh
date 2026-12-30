#!/usr/bin/env bash
# Adds the Task 3 CI/CD pipeline to the devops-task2 repository
set -e
[ -f compose.yaml ] || { echo "Run this inside the project folder"; exit 1; }
mkdir -p .github/workflows api/test

cat > api/src/app.js <<'EOF'
const express = require('express');

// Database and cache are passed in, so tests can use fake ones
function createApp(db, cache) {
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

  return app;
}

module.exports = { createApp };
EOF

cat > api/src/server.js <<'EOF'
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
EOF

cat > api/test/app.test.js <<'EOF'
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
EOF

cat > eslint.config.mjs <<'EOF'
const rules = { 'no-undef': 'error', 'no-unused-vars': 'error' };

export default [
  {
    files: ['api/**/*.js'],
    languageOptions: {
      sourceType: 'commonjs',
      globals: { console: 'readonly', process: 'readonly', fetch: 'readonly' },
    },
    rules,
  },
  {
    files: ['web/src/**/*.js'],
    languageOptions: {
      sourceType: 'script',
      globals: { document: 'readonly', fetch: 'readonly' },
    },
    rules,
  },
];
EOF

cat > .github/workflows/ci-cd.yml <<'EOF'
name: CI-CD Pipeline

on:
  push:
    branches: [main]
  workflow_dispatch:

permissions:
  contents: read

jobs:
  lint:
    name: Lint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: actions/setup-node@v6
        with:
          node-version: 24
      - run: npx --yes eslint@9 api/src api/test web/src

  test:
    name: Unit tests
    needs: lint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: actions/setup-node@v6
        with:
          node-version: 24
          cache: npm
          cache-dependency-path: api/package-lock.json
      - run: npm ci
        working-directory: api
      - run: node --test
        working-directory: api

  deploy:
    name: Deploy and verify
    needs: test
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - name: Create a temporary password
        run: |
          openssl rand -hex 16 > secrets/db_password.txt
          chmod 644 secrets/db_password.txt
      - name: Build and start the stack
        run: |
          echo "START=$(date +%s)" >> "$GITHUB_ENV"
          docker compose up -d --build --wait --wait-timeout 120
      - name: Smoke test
        run: curl -fsS --retry 5 --retry-all-errors http://localhost:8080/api/status | tee response.json
      - name: Report deployment metrics
        if: always()
        run: |
          {
            echo "## Deployment report"
            echo "| Metric | Value |"
            echo "|---|---|"
            echo "| Status | ${{ job.status }} |"
            echo "| Commit | ${GITHUB_SHA::7} |"
            echo "| Deploy time | $(( $(date +%s) - ${START:-$(date +%s)} )) s |"
            for s in api web; do
              echo "| $s image size | $(docker image inspect task2-$s --format '{{.Size}}' | numfmt --to=si) |"
            done
            echo '### Containers'
            echo '```'
            docker compose ps --format 'table {{.Service}}\t{{.Status}}'
            echo '```'
            echo '### App response'
            echo '```json'
            cat response.json || echo "no response"
            echo
            echo '```'
          } >> "$GITHUB_STEP_SUMMARY"
      - name: Show logs if something failed
        if: failure()
        run: docker compose logs
      - name: Clean up
        if: always()
        run: docker compose down -v
EOF

grep -q "CI/CD pipeline" README.md || cat >> README.md <<'EOF'

## Task 3: CI/CD pipeline
Every push to main runs GitHub Actions: lint (ESLint), unit tests (node:test), then a test deployment on the runner with a smoke test. Metrics appear in the run summary.
EOF

rm -- "$0"
git add -A
git commit -m "Add CI/CD pipeline (Task 3)"
git push
echo "DONE: now open the Actions tab on GitHub"
