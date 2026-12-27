const { app, ensureReady } = require('../src/server');

module.exports = async function handler(req, res) {
  await ensureReady();
  app.server.emit('request', req, res);
};
