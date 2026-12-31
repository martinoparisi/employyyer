// Backup di employyyer: un JSON coi dati e le foto degli scontrini a parte, un token.
// PUT/GET /backup — il JSON. PUT/GET /photos/<uuid>.jpg — una foto, caricata una volta sola.
const http = require('http');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const TOKEN = process.env.BACKUP_TOKEN || '';
if (TOKEN.length < 32) {
  console.error('BACKUP_TOKEN mancante o più corto di 32 caratteri');
  process.exit(1);
}
const DIR = process.env.DATA_DIR || '/data';
const HISTORY = path.join(DIR, 'history');
const PHOTOS = path.join(DIR, 'photos');
const FILE = path.join(DIR, 'backup.json');
const MAX_JSON = 20 * 1024 * 1024;
const MAX_PHOTO = 5 * 1024 * 1024;
const KEEP_DAYS = 30;
const PHOTO_URL = /^\/photos\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.jpg$/i;
fs.mkdirSync(HISTORY, { recursive: true });
fs.mkdirSync(PHOTOS, { recursive: true });

function authorized(header = '') {
  const a = Buffer.from(header);
  const b = Buffer.from(`Bearer ${TOKEN}`);
  return a.length === b.length && crypto.timingSafeEqual(a, b);
}

/** Legge il corpo fino a `max` byte; oltre risponde 413 e non chiama `done`. */
function readBody(req, max, end, done) {
  const chunks = [];
  let size = 0;
  req.on('data', (c) => {
    size += c.length;
    if (size > max) {
      end(413);
      req.destroy();
    } else {
      chunks.push(c);
    }
  });
  req.on('end', () => {
    if (size <= max) done(Buffer.concat(chunks));
  });
}

/** Scrittura atomica: un'interruzione a metà non rovina la copia buona. */
function writeAtomic(file, body) {
  fs.writeFileSync(`${file}.tmp`, body);
  fs.renameSync(`${file}.tmp`, file);
}

const server = http.createServer((req, res) => {
  const end = (code, body = '', type = 'application/json') => {
    res.writeHead(code, { 'Content-Type': type });
    res.end(body);
  };
  const photo = req.url.match(PHOTO_URL);
  if (req.url !== '/backup' && !photo) return end(404);
  if (!authorized(req.headers.authorization)) return end(401);

  if (photo) {
    const file = path.join(PHOTOS, `${photo[1].toLowerCase()}.jpg`);
    if (req.method === 'GET') {
      return fs.readFile(file, (err, data) => (err ? end(404) : end(200, data, 'image/jpeg')));
    }
    if (req.method !== 'PUT') return end(405);
    return readBody(req, MAX_PHOTO, end, (body) => {
      // solo JPEG: l'app manda sempre JPEG
      if (body.length < 3 || body[0] !== 0xff || body[1] !== 0xd8 || body[2] !== 0xff) return end(400);
      try {
        writeAtomic(file, body);
        end(200, '{"ok":true}');
      } catch (e) {
        console.error(e);
        end(500);
      }
    });
  }

  if (req.method === 'GET') {
    return fs.readFile(FILE, (err, data) => (err ? end(404) : end(200, data)));
  }
  if (req.method !== 'PUT') return end(405);
  readBody(req, MAX_JSON, end, (body) => {
    try {
      const data = JSON.parse(body);
      if (!Array.isArray(data.jobs) || !Array.isArray(data.entries) || !Array.isArray(data.expenses)) throw new Error('forma');
    } catch {
      return end(400);
    }
    try {
      writeAtomic(FILE, body);
      // una copia per giorno, le ultime KEEP_DAYS
      fs.writeFileSync(path.join(HISTORY, `${new Date().toISOString().slice(0, 10)}.json`), body);
      for (const old of fs.readdirSync(HISTORY).sort().slice(0, -KEEP_DAYS)) fs.unlinkSync(path.join(HISTORY, old));
      end(200, '{"ok":true}');
    } catch (e) {
      console.error(e);
      end(500);
    }
  });
});
server.listen(process.env.PORT || 3000, () => console.log(`employyyer backup in ascolto su :${server.address().port}`));
