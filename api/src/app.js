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
