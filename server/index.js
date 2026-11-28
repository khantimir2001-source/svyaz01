require('dotenv').config();
const express = require('express');
const cors = require('cors');
const bcrypt = require('bcryptjs');
const jwt = require('jsonwebtoken');
const http = require('http');
const WebSocket = require('ws');
const multer = require('multer');
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const db = require('./db');
const admin = require('firebase-admin');

// Firebase Admin is enabled only when a readable service-account file is configured.
let firebaseMessaging = null;
try {
  const credentialPath = process.env.GOOGLE_APPLICATION_CREDENTIALS || '/etc/svyaz/firebase-admin.json';
  if (fs.existsSync(credentialPath)) {
    const serviceAccount = require(credentialPath);
    if (!admin.apps.length) admin.initializeApp({ credential: admin.credential.cert(serviceAccount), projectId: serviceAccount.project_id });
    firebaseMessaging = admin.messaging();
    console.log('Firebase Admin initialized for project', serviceAccount.project_id);
  } else {
    console.warn('Firebase Admin disabled: service-account file not found');
  }
} catch (e) { console.error('Firebase Admin initialization failed:', e.message); }

const app = express();
const server = http.createServer(app);
const wss = new WebSocket.Server({ server, path: '/ws' });
const PORT = Number(process.env.PORT || 8787);
const HOST = process.env.HOST || '0.0.0.0';
const SECRET = process.env.JWT_SECRET || 'development-only-change-this-secret';
const MAX_MESSAGE_LENGTH = 32000;
const MEDIA_DIR = path.join(__dirname, 'data', 'media');
fs.mkdirSync(MEDIA_DIR, { recursive: true });
const upload = multer({ dest: MEDIA_DIR, limits: { fileSize: 40 * 1024 * 1024 } });

const AVATAR_DIR = path.join(__dirname, 'data', 'avatars');
fs.mkdirSync(AVATAR_DIR, { recursive: true });
const avatarUpload = multer({
  storage: multer.memoryStorage(),
  limits: { fileSize: 5 * 1024 * 1024 }
});

app.use(cors());
app.use(express.json({ limit: '1mb' }));
const sockets = new Map(); // user id -> Set<WebSocket>

function sign(user) {
  return jwt.sign({ id: user.id, username: user.username }, SECRET, { expiresIn: '30d' });
}
function auth(req, res, next) {
  const h = req.headers.authorization || '';
  if (!h.startsWith('Bearer ')) return res.status(401).json({ error: 'unauthorized' });
  try { req.user = jwt.verify(h.slice(7), SECRET); next(); }
  catch { return res.status(401).json({ error: 'invalid_token' }); }
}
function publicUser(user) {
  return { id: Number(user.id), username: user.username, createdAt: user.created_at ?? user.createdAt ?? null };
}
function isMember(conversationId, userId) {
  return !!db.prepare('SELECT 1 FROM conversation_members WHERE conversation_id=? AND user_id=?').get(conversationId, userId);
}
function logConversationAction(conversationId, actorId, action, details = {}) {
  db.prepare('INSERT INTO conversation_actions(conversation_id,actor_id,action,details_json,created_at) VALUES(?,?,?,?,?)')
    .run(conversationId, actorId || null, action, JSON.stringify(details), Date.now());
}
function sendToUser(userId, data) {
  const set = sockets.get(String(userId));
  if (!set) return;
  const payload = JSON.stringify(data);
  for (const socket of set) if (socket.readyState === WebSocket.OPEN) socket.send(payload);
}

async function sendPush(userId, { title, body, data = {}, channelId = 'messages' }) {
  if (!firebaseMessaging) return;
  if (data.senderId && db.prepare('SELECT 1 FROM muted_users WHERE user_id=? AND muted_user_id=?').get(Number(userId), Number(data.senderId))) return;
  const rows = db.prepare('SELECT token FROM push_tokens WHERE user_id=?').all(Number(userId));
  if (!rows.length) return;
  const tokens = rows.map(r => r.token);
  try {
    const result = await firebaseMessaging.sendEachForMulticast({
      tokens,
      notification: { title: String(title || 'связЬ'), body: String(body || 'Новое событие') },
      data: Object.fromEntries(Object.entries(data).map(([k,v]) => [String(k), String(v)])),
      android: { priority: 'high', notification: { channelId, sound: 'default' } }
    });
    const invalid = [];
    result.responses.forEach((r, i) => {
      if (!r.success && ['messaging/registration-token-not-registered','messaging/invalid-registration-token'].includes(r.error?.code)) invalid.push(tokens[i]);
    });
    if (invalid.length) { const del = db.prepare('DELETE FROM push_tokens WHERE token=?'); for (const token of invalid) del.run(token); }
  } catch (e) { console.error('FCM send failed:', e.message); }
}
function messageDto(row) {
  return {
    id: Number(row.id), clientId: row.client_id ?? row.clientId,
    senderId: Number(row.sender_id ?? row.senderId),
    recipientId: String(row.recipient_id ?? row.recipientId ?? ''),
    conversationId: row.conversation_id ?? row.conversationId,
    body: row.body, createdAt: Number(row.created_at ?? row.createdAt),
    ttl: Number(row.ttl ?? 8), hopCount: Number(row.hop_count ?? row.hopCount ?? 0),
    encrypted: !!Number(row.encrypted ?? 0), attachmentId: row.attachment_id ?? null,
    messageType: row.message_type ?? 'text',
    editedAt: row.edited_at == null ? null : Number(row.edited_at),
    deletedAt: row.deleted_at == null ? null : Number(row.deleted_at),
    replyTo: row.reply_to ?? null,
    reactions: db.prepare(`SELECT mr.emoji, mr.user_id AS userId, u.username
      FROM message_reactions mr JOIN users u ON u.id=mr.user_id
      WHERE mr.message_id=? ORDER BY mr.created_at ASC`).all(Number(row.id)),
  };
}
// Register/unregister this device's FCM token. Tokens are private to the authenticated user.
app.post('/push/register', auth, (req, res) => {
  const token = String(req.body.token || '').trim();
  const platform = String(req.body.platform || 'android').toLowerCase();
  if (token.length < 40 || token.length > 4096 || !['android','ios'].includes(platform)) return res.status(400).json({ error: 'Некорректный push-токен.' });
  const now = Date.now();
  db.prepare(`INSERT INTO push_tokens(user_id,token,platform,created_at,updated_at) VALUES(?,?,?,?,?)
    ON CONFLICT(token) DO UPDATE SET user_id=excluded.user_id,platform=excluded.platform,updated_at=excluded.updated_at`)
    .run(Number(req.user.id), token, platform, now, now);
  return res.json({ registered: true });
});
app.delete('/push/register', auth, (req, res) => {
  const token = String(req.body.token || '').trim();
  const result = db.prepare('DELETE FROM push_tokens WHERE token=? AND user_id=?').run(token, Number(req.user.id));
  return res.json({ deleted: result.changes > 0 });
});
app.get('/push/status', auth, (_req, res) => res.json({ enabled: !!firebaseMessaging }));

// Create a 1:1 call. Media is peer-to-peer; this server only coordinates signaling.
app.post('/calls', auth, async (req, res) => {
  const conversationId = String(req.body.conversationId || '').trim();
  const callType = String(req.body.callType || 'audio');
  if (!['audio','video','screen'].includes(callType)) return res.status(400).json({ error: 'Неизвестный тип звонка.' });
  if (!isMember(conversationId, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к чату.' });
  const members = db.prepare('SELECT user_id FROM conversation_members WHERE conversation_id=?').all(conversationId);
  if (members.length !== 2) return res.status(400).json({ error: 'Звонки пока доступны только в личных чатах.' });
  const calleeId = Number(members.find(m => Number(m.user_id) !== Number(req.user.id))?.user_id);
  if (!calleeId) return res.status(400).json({ error: 'Не найден собеседник.' });

  const existingCall = db.prepare(`
    SELECT id FROM calls
    WHERE conversation_id=? AND status IN ('ringing','active')
    ORDER BY created_at DESC LIMIT 1
  `).get(conversationId);

  if (existingCall) {
    return res.status(409).json({
      error: 'В этом чате уже есть активный звонок.',
      callId: existingCall.id
    });
  }

  const id = crypto.randomUUID(), now = Date.now();
  db.prepare('INSERT INTO calls(id,conversation_id,caller_id,callee_id,call_type,status,created_at) VALUES(?,?,?,?,?,?,?)')
    .run(id, conversationId, Number(req.user.id), calleeId, callType, 'ringing', now);
  const caller = db.prepare('SELECT username,display_name FROM users WHERE id=?').get(Number(req.user.id));
  const event = { type: 'call_incoming', call: { id, conversationId, callerId: Number(req.user.id), callerName: caller.display_name || caller.username, callType, status: 'ringing', createdAt: now } };
  sendToUser(calleeId, event);
  await sendPush(calleeId, { title: caller.display_name || caller.username, body: callType === 'audio' ? 'Входящий аудиозвонок' : callType === 'video' ? 'Входящий видеозвонок' : 'Входящая демонстрация экрана', data: { kind: 'call', callId: id, conversationId, callType, senderId: Number(req.user.id) }, channelId: 'calls' });
  return res.status(201).json({ call: { id, conversationId, callerId: Number(req.user.id), calleeId, callType, status: 'ringing', createdAt: now } });
});
app.patch('/calls/:id', auth, (req, res) => {
  const id = String(req.params.id);
  const action = String(req.body.action || '');
  const call = db.prepare('SELECT * FROM calls WHERE id=?').get(id);
  if (!call) return res.status(404).json({ error: 'Звонок не найден.' });
  const me = Number(req.user.id);
  if (![Number(call.caller_id), Number(call.callee_id)].includes(me)) return res.status(403).json({ error: 'Нет доступа к звонку.' });
  const now = Date.now();
  let status;
  if (action === 'answer' && me === Number(call.callee_id) && call.status === 'ringing') { status = 'active'; db.prepare("UPDATE calls SET status='active',answered_at=? WHERE id=?").run(now,id); }
  else if (action === 'reject' && me === Number(call.callee_id) && call.status === 'ringing') { status = 'rejected'; db.prepare("UPDATE calls SET status='rejected',ended_at=? WHERE id=?").run(now,id); }
  else if (action === 'end' && ['ringing','active'].includes(call.status)) { status = 'ended'; db.prepare("UPDATE calls SET status='ended',ended_at=? WHERE id=?").run(now,id); }
  else return res.status(409).json({ error: 'Недопустимый переход состояния звонка.' });
  const peer = me === Number(call.caller_id) ? Number(call.callee_id) : Number(call.caller_id);
  const event = { type: 'call_state', callId: id, conversationId: call.conversation_id, status, actorId: me, at: now };
  sendToUser(peer,event); sendToUser(me,event);
  return res.json({ callId:id, status, at:now });
});
app.get('/calls', auth, (req, res) => {
  const rows = db.prepare('SELECT * FROM calls WHERE caller_id=? OR callee_id=? ORDER BY created_at DESC LIMIT 100').all(Number(req.user.id),Number(req.user.id));
  return res.json({ calls: rows.map(r => ({ id:r.id, conversationId:r.conversation_id, callerId:Number(r.caller_id), calleeId:Number(r.callee_id), callType:r.call_type, status:r.status, createdAt:r.created_at, answeredAt:r.answered_at, endedAt:r.ended_at })) });
});

app.get('/health', (_req, res) => res.json({ ok: true, app: 'связЬ', version: '1.5.0' }));

app.post('/auth/register', async (req, res) => {
  const username = String(req.body.username || '').trim();
  const password = String(req.body.password || '');
  if (!/^[a-zA-Z0-9_.-]{3,32}$/.test(username)) {
    return res.status(400).json({ error: 'Имя: 3–32 символа, латиница, цифры, точка, дефис или _.' });
  }
  if (password.length < 8 || password.length > 128) {
    return res.status(400).json({ error: 'Пароль должен содержать от 8 до 128 символов.' });
  }
  try {
    const hash = await bcrypt.hash(password, 12);
    const r = db.prepare('INSERT INTO users(username,password_hash,created_at) VALUES(?,?,?)')
      .run(username, hash, Date.now());
    const user = { id: Number(r.lastInsertRowid), username };
    return res.status(201).json({ token: sign(user), user });
  } catch (e) {
    if (String(e.message).includes('UNIQUE')) return res.status(409).json({ error: 'Это имя пользователя уже используется.' });
    console.error(e); return res.status(500).json({ error: 'Не удалось создать аккаунт.' });
  }
});

app.post('/auth/login', async (req, res) => {
  const identifier = String(req.body.username || req.body.identifier || '').trim();
  const password = String(req.body.password || '');
  const user = db.prepare('SELECT * FROM users WHERE username=? COLLATE NOCASE LIMIT 1')
    .get(identifier);
  if (!user || !(await bcrypt.compare(password, user.password_hash))) return res.status(401).json({ error: 'Неверный логин или пароль.' });
  db.prepare('UPDATE users SET last_seen_at=? WHERE id=?').run(Date.now(), user.id);
  return res.json({ token: sign(user), user: { id: user.id, username: user.username } });
});

// Device public-key directory. Private keys never leave the client.
app.post('/crypto/devices', auth, (req, res) => {
  const deviceId = String(req.body.deviceId || '').trim();
  const encryptionPublicKey = String(req.body.encryptionPublicKey || '').trim();
  const signingPublicKey = String(req.body.signingPublicKey || '').trim();
  if (!/^[A-Za-z0-9._:-]{8,128}$/.test(deviceId) ||
      !/^[A-Za-z0-9+/=_-]{40,256}$/.test(encryptionPublicKey) ||
      !/^[A-Za-z0-9+/=_-]{40,256}$/.test(signingPublicKey)) {
    return res.status(400).json({ error: 'Некорректные данные криптографического устройства.' });
  }
  const now = Date.now();
  db.prepare(`INSERT INTO devices(id,user_id,public_key,signing_public_key,last_seen,created_at)
    VALUES(?,?,?,?,?,?)
    ON CONFLICT(id) DO UPDATE SET
      user_id=excluded.user_id,
      public_key=excluded.public_key,
      signing_public_key=excluded.signing_public_key,
      last_seen=excluded.last_seen`).run(
        deviceId, Number(req.user.id), encryptionPublicKey, signingPublicKey, now, now
      );
  return res.status(201).json({ deviceId, registered: true, updatedAt: now });
});

app.get('/crypto/users/:userId/devices', auth, (req, res) => {
  const userId = Number(req.params.userId);
  if (!Number.isInteger(userId) || userId <= 0) return res.status(400).json({ error: 'Некорректный ID пользователя.' });
  const allowed = db.prepare(`SELECT 1 FROM conversation_members a
    JOIN conversation_members b ON a.conversation_id=b.conversation_id
    WHERE a.user_id=? AND b.user_id=? LIMIT 1`).get(Number(req.user.id), userId);
  if (!allowed && userId !== Number(req.user.id)) return res.status(403).json({ error: 'Нет общего чата с этим пользователем.' });
  const rows = db.prepare(`SELECT id,public_key AS encryptionPublicKey,
    signing_public_key AS signingPublicKey,last_seen AS lastSeen
    FROM devices WHERE user_id=? ORDER BY created_at ASC`).all(userId);
  return res.json({ userId, devices: rows });
});

app.delete('/crypto/devices/:deviceId', auth, (req, res) => {
  const result = db.prepare('DELETE FROM devices WHERE id=? AND user_id=?')
    .run(String(req.params.deviceId), Number(req.user.id));
  return res.json({ deleted: result.changes > 0 });
});

app.get('/auth/me', auth, (req, res) => {
  const user = db.prepare('SELECT id,username,email,phone,display_name,about,avatar_url,created_at,last_seen_at FROM users WHERE id=?').get(req.user.id);
  if (!user) return res.status(404).json({ error: 'Пользователь не найден.' });
  return res.json({ user: {
    id: Number(user.id), username: user.username, email: user.email || null, phone: user.phone || null,
    displayName: user.display_name || '', about: user.about || '',
    avatarUrl: user.avatar_url || null,
    createdAt: user.created_at, lastSeenAt: user.last_seen_at
  }});
});


app.post('/profile/avatar', auth, avatarUpload.single('file'), (req, res) => {
  if (!req.file) return res.status(400).json({ error: 'Файл не получен.' });

  const b = req.file.buffer;
  let ext = null;

  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) ext = 'jpg';
  else if (b.length >= 8 && b.subarray(0, 8).equals(Buffer.from([137,80,78,71,13,10,26,10]))) ext = 'png';
  else if (b.length >= 12 && b.toString('ascii', 0, 4) === 'RIFF' &&
           b.toString('ascii', 8, 12) === 'WEBP') ext = 'webp';

  if (!ext) return res.status(400).json({ error: 'Поддерживаются только JPEG, PNG и WebP.' });

  const filename = `${crypto.randomUUID()}.${ext}`;
  const avatarUrl = `/profile/avatar/${filename}`;
  const target = path.join(AVATAR_DIR, filename);
  const userId = Number(req.user.id);

  try {
    fs.writeFileSync(target, b, { flag: 'wx' });

    const old = db.prepare('SELECT avatar_url FROM users WHERE id=?').get(userId);
    db.prepare('UPDATE users SET avatar_url=? WHERE id=?').run(avatarUrl, userId);

    if (old?.avatar_url?.startsWith('/profile/avatar/')) {
      const oldName = old.avatar_url.slice('/profile/avatar/'.length);
      if (oldName && path.basename(oldName) === oldName && oldName !== filename) {
        fs.unlink(path.join(AVATAR_DIR, oldName), () => {});
      }
    }

    return res.json({ avatarUrl });
  } catch (e) {
    fs.unlink(target, () => {});
    console.error('[AVATAR] Upload failed:', e.message);
    return res.status(500).json({ error: 'Не удалось сохранить аватар.' });
  }
});

app.get('/profile/avatar/:filename', auth, (req, res) => {
  const filename = String(req.params.filename || '');

  if (!/^(group_)?[a-f0-9-]{36}\.(jpg|png|webp)$/.test(filename)) {
    return res.status(400).json({ error: 'Некорректное имя файла.' });
  }

  const avatarUrl = `/profile/avatar/${filename}`;
  const myId = Number(req.user.id);

  if (filename.startsWith('group_')) {
    const group = db.prepare(
      'SELECT id FROM conversations WHERE avatar_url=? AND is_group=1'
    ).get(avatarUrl);

    if (!group) return res.status(404).json({ error: 'Аватар группы не найден.' });
    if (!isMember(group.id, myId)) {
      return res.status(403).json({ error: 'Нет доступа к аватару группы.' });
    }
  } else {
    const owner = db.prepare('SELECT id FROM users WHERE avatar_url=?').get(avatarUrl);
    if (!owner) return res.status(404).json({ error: 'Аватар не найден.' });

    const ownerId = Number(owner.id);
    const allowed = ownerId === myId || db.prepare(`
      SELECT 1 FROM conversation_members a
      JOIN conversation_members b ON a.conversation_id=b.conversation_id
      WHERE a.user_id=? AND b.user_id=? LIMIT 1
    `).get(myId, ownerId);

    if (!allowed) return res.status(403).json({ error: 'Нет доступа к аватару.' });
  }

  const file = path.join(AVATAR_DIR, filename);
  if (!fs.existsSync(file)) return res.status(404).json({ error: 'Файл не найден.' });

  res.setHeader('Cache-Control', 'private, max-age=3600');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.type(filename.endsWith('.jpg') ? 'image/jpeg' :
           filename.endsWith('.png') ? 'image/png' : 'image/webp');

  return res.sendFile(file);
});

app.patch('/profile', auth, (req, res) => {
  console.log('[PROFILE] PATCH reached', {
  userId: req.user?.id,
  contentType: req.headers['content-type'],
  bodyKeys: Object.keys(req.body || {})
});
  const displayName = String(req.body.displayName || '').trim();
  const about = String(req.body.about || '').trim();
  if (displayName.length > 48 || about.length > 160) {
    return res.status(400).json({ error: 'Имя — до 48 символов, описание — до 160 символов.' });
  }
  db.prepare('UPDATE users SET display_name=?,about=? WHERE id=?')
    .run(displayName || null, about || null, Number(req.user.id));
  const user = db.prepare('SELECT id,username,email,phone,display_name,about,avatar_url,created_at,last_seen_at FROM users WHERE id=?').get(Number(req.user.id));
  return res.json({ user: {
    id: Number(user.id), username: user.username, email: user.email || null, phone: user.phone || null,
    displayName: user.display_name || '', about: user.about || '',
    avatarUrl: user.avatar_url || null,
    createdAt: user.created_at, lastSeenAt: user.last_seen_at
  }});
});

app.get('/users/:userId/profile', auth, (req, res) => {
  const userId = Number(req.params.userId);
  if (!Number.isInteger(userId) || userId <= 0) return res.status(400).json({ error: 'Некорректный ID пользователя.' });
  const allowed = userId === Number(req.user.id) || db.prepare(`
    SELECT 1 FROM conversation_members a
    JOIN conversation_members b ON a.conversation_id=b.conversation_id
    WHERE a.user_id=? AND b.user_id=? LIMIT 1
  `).get(Number(req.user.id), userId);
  if (!allowed) return res.status(403).json({ error: 'Профиль доступен только участникам общего чата.' });
  const user = db.prepare(`SELECT id,username,display_name,about,avatar_url,created_at,last_seen_at
    FROM users WHERE id=?`).get(userId);
  if (!user) return res.status(404).json({ error: 'Пользователь не найден.' });
  return res.json({ user: {
    id: Number(user.id), username: user.username, email: user.email || null, phone: user.phone || null,
    displayName: user.display_name || '', about: user.about || '',
    avatarUrl: user.avatar_url || null,
    createdAt: user.created_at, lastSeenAt: user.last_seen_at
  }});
});

// Notification mute is account-level and does not block messages or calls.
app.get('/users/:userId/mute', auth, (req, res) => {
  const targetId = Number(req.params.userId);
  if (!Number.isInteger(targetId) || targetId <= 0) {
    return res.status(400).json({ error: 'Некорректный пользователь.' });
  }
  if (targetId === Number(req.user.id)) return res.json({ muted: false });
  const muted = !!db.prepare('SELECT 1 FROM muted_users WHERE user_id=? AND muted_user_id=?')
    .get(Number(req.user.id), targetId);
  return res.json({ muted });
});
app.put('/users/:userId/mute', auth, (req, res) => {
  const targetId = Number(req.params.userId);
  if (!Number.isInteger(targetId) || targetId <= 0 || targetId === Number(req.user.id)) {
    return res.status(400).json({ error: 'Некорректный пользователь.' });
  }
  if (!db.prepare('SELECT 1 FROM users WHERE id=?').get(targetId)) return res.status(404).json({ error: 'Пользователь не найден.' });
  db.prepare('INSERT OR IGNORE INTO muted_users(user_id,muted_user_id,created_at) VALUES(?,?,?)')
    .run(Number(req.user.id), targetId, Date.now());
  return res.json({ muted: true });
});
app.delete('/users/:userId/mute', auth, (req, res) => {
  const targetId = Number(req.params.userId);
  if (!Number.isInteger(targetId) || targetId <= 0 || targetId === Number(req.user.id)) {
    return res.status(400).json({ error: 'Некорректный пользователь.' });
  }
  db.prepare('DELETE FROM muted_users WHERE user_id=? AND muted_user_id=?').run(Number(req.user.id), targetId);
  return res.json({ muted: false });
});

app.get('/users/search', auth, (req, res) => {
  const q = String(req.query.q || '').trim();
  if (q.length < 2 || q.length > 32) return res.status(400).json({ error: 'Введите от 2 до 32 символов.' });
  const users = db.prepare(`SELECT id,username,created_at FROM users WHERE instr(lower(username),lower(?))>0 AND id<>? ORDER BY username LIMIT 20`).all(q, req.user.id);
  return res.json({ users: users.map(publicUser), count: users.length });
});

app.get('/conversations', auth, (req, res) => {
  const rows = db.prepare(`
    SELECT c.id, c.is_group, c.title, c.updated_at,
      (SELECT u.username FROM conversation_members cm2 JOIN users u ON u.id=cm2.user_id
       WHERE cm2.conversation_id=c.id AND cm2.user_id<>? LIMIT 1) AS peer_username,
      (SELECT cm2.user_id FROM conversation_members cm2
       WHERE cm2.conversation_id=c.id AND cm2.user_id<>? LIMIT 1) AS peer_id,
      (SELECT m.body FROM messages m WHERE m.conversation_id=c.id ORDER BY m.created_at DESC,m.id DESC LIMIT 1) AS last_message,
      (SELECT m.created_at FROM messages m WHERE m.conversation_id=c.id ORDER BY m.created_at DESC,m.id DESC LIMIT 1) AS last_message_at,
      (SELECT COUNT(*) FROM conversation_members cm3 WHERE cm3.conversation_id=c.id) AS member_count,
      cm.role AS my_role
    FROM conversations c JOIN conversation_members cm ON cm.conversation_id=c.id
    WHERE cm.user_id=? ORDER BY COALESCE(last_message_at,c.updated_at) DESC
  `).all(req.user.id, req.user.id, req.user.id);
  return res.json({ conversations: rows.map(r => ({
    id: r.id, isGroup: !!r.is_group, title: r.title || r.peer_username || 'Личный чат',
    peerId: r.peer_id == null ? null : Number(r.peer_id), peerUsername: r.peer_username || null,
    memberCount: Number(r.member_count || 0), myRole: r.my_role || 'member',
    lastMessage: r.last_message || '', updatedAt: Number(r.last_message_at || r.updated_at),
  })) });
});

// Create a group. The creator becomes its owner; supplied users become members.
app.post('/conversations/group', auth, (req, res) => {
  const title = String(req.body.title || '').trim();
  const rawIds = Array.isArray(req.body.memberIds) ? req.body.memberIds : [];
  if (title.length < 2 || title.length > 48) return res.status(400).json({ error: 'Название группы должно содержать от 2 до 48 символов.' });
  const memberIds = [...new Set(rawIds.map(Number).filter(id => Number.isInteger(id) && id > 0 && id !== Number(req.user.id)))];
  if (memberIds.length > 99) return res.status(400).json({ error: 'Можно добавить не более 99 участников.' });
  if (memberIds.length > 0) {
    const placeholders = memberIds.map(() => '?').join(',');
    const found = db.prepare(`SELECT id FROM users WHERE id IN (${placeholders})`).all(...memberIds);
    if (found.length !== memberIds.length) return res.status(400).json({ error: 'Один или несколько пользователей не найдены.' });
  }
  const id = `grp_${crypto.randomUUID()}`;
  const now = Date.now();
  const create = db.transaction(() => {
    db.prepare('INSERT INTO conversations(id,is_group,title,created_at,updated_at) VALUES(?,1,?,?,?)').run(id, title, now, now);
    const add = db.prepare('INSERT INTO conversation_members(conversation_id,user_id,joined_at,role) VALUES(?,?,?,?)');
    add.run(id, Number(req.user.id), now, 'owner');
    for (const memberId of memberIds) add.run(id, memberId, now, 'member');
  });
  create();
  logConversationAction(id, Number(req.user.id), 'group_created', { title });
  const members = db.prepare('SELECT u.id,u.username,cm.role FROM conversation_members cm JOIN users u ON u.id=cm.user_id WHERE cm.conversation_id=? ORDER BY cm.joined_at').all(id);
  const conversation = { id, isGroup: true, title, peerId: null, peerUsername: null, memberCount: members.length, myRole: 'owner', lastMessage: '', updatedAt: now };
  for (const memberId of memberIds) sendToUser(memberId, { type: 'conversation', conversation });
  return res.status(201).json({ conversation, members: members.map(m => ({ id: Number(m.id), username: m.username, role: m.role })) });
});

app.get('/conversations/:id/members', auth, (req, res) => {
  const id = String(req.params.id);
  if (!isMember(id, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к этому чату.' });
  const rows = db.prepare("SELECT u.id,u.username,cm.role,cm.joined_at FROM conversation_members cm JOIN users u ON u.id=cm.user_id WHERE cm.conversation_id=? ORDER BY CASE cm.role WHEN 'owner' THEN 0 WHEN 'admin' THEN 1 ELSE 2 END,cm.joined_at").all(id);
  return res.json({ members: rows.map(m => ({ id: Number(m.id), username: m.username, role: m.role, joinedAt: Number(m.joined_at) })) });
});

app.get('/conversations/:id/profile', auth, (req, res) => {
  const id = String(req.params.id);
  if (!isMember(id, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к группе.' });
  const group = db.prepare(`SELECT c.*, cm.role AS my_role FROM conversations c
    JOIN conversation_members cm ON cm.conversation_id=c.id AND cm.user_id=?
    WHERE c.id=? AND c.is_group=1`).get(Number(req.user.id), id);
  if (!group) return res.status(404).json({ error: 'Группа не найдена.' });
  const members = db.prepare(`SELECT u.id,u.username,u.display_name,u.about,u.avatar_url,cm.role,cm.joined_at
    FROM conversation_members cm JOIN users u ON u.id=cm.user_id
    WHERE cm.conversation_id=? ORDER BY CASE cm.role WHEN 'owner' THEN 0 WHEN 'admin' THEN 1 ELSE 2 END,cm.joined_at`).all(id);
  return res.json({ group: {
    id: group.id, title: group.title, description: group.description || '', avatarUrl: group.avatar_url || null,
    createdAt: group.created_at, updatedAt: group.updated_at, myRole: group.my_role,
    membersCanInvite: !!group.members_can_invite, membersCanEditInfo: !!group.members_can_edit_info,
    membersCanStartCalls: !!group.members_can_start_calls, memberCount: members.length,
  }, members: members.map(m => ({ id:Number(m.id), username:m.username, displayName:m.display_name || '', about:m.about || '', avatarUrl:m.avatar_url || null, role:m.role, joinedAt:m.joined_at })) });
});

app.patch('/conversations/:id/profile', auth, (req, res) => {
  const id = String(req.params.id);
  const me = db.prepare('SELECT role FROM conversation_members WHERE conversation_id=? AND user_id=?').get(id, Number(req.user.id));
  const group = db.prepare('SELECT is_group,members_can_edit_info FROM conversations WHERE id=?').get(id);
  if (!group || !group.is_group) return res.status(404).json({ error: 'Группа не найдена.' });
  if (!me) return res.status(403).json({ error: 'Нет доступа к группе.' });
  if (!['owner','admin'].includes(me.role) && !group.members_can_edit_info) return res.status(403).json({ error: 'Изменять описание может только администрация группы.' });
  const title = String(req.body.title ?? '').trim();
  const description = String(req.body.description ?? '').trim();
  if (title.length < 2 || title.length > 48 || description.length > 500) return res.status(400).json({ error: 'Название: 2–48 символов, описание: до 500 символов.' });
  db.prepare('UPDATE conversations SET title=?,description=?,updated_at=? WHERE id=?').run(title, description || null, Date.now(), id);
  logConversationAction(id, Number(req.user.id), 'profile_updated', { title });
  return res.json({ updated: true });
});

app.patch('/conversations/:id/settings', auth, (req, res) => {
  const id = String(req.params.id);
  const me = db.prepare('SELECT role FROM conversation_members WHERE conversation_id=? AND user_id=?').get(id, Number(req.user.id));
  const group = db.prepare('SELECT is_group FROM conversations WHERE id=?').get(id);
  if (!group || !group.is_group) return res.status(404).json({ error: 'Группа не найдена.' });
  if (!me || me.role !== 'owner') return res.status(403).json({ error: 'Настройки доступны только владельцу группы.' });
  const invite = req.body.membersCanInvite === true ? 1 : 0;
  const edit = req.body.membersCanEditInfo === true ? 1 : 0;
  const current = db.prepare('SELECT members_can_start_calls FROM conversations WHERE id=?').get(id);
  const calls = req.body.membersCanStartCalls === undefined ? Number(current.members_can_start_calls) : (req.body.membersCanStartCalls === false ? 0 : 1);
  db.prepare('UPDATE conversations SET members_can_invite=?,members_can_edit_info=?,members_can_start_calls=?,updated_at=? WHERE id=?')
    .run(invite, edit, calls, Date.now(), id);
  logConversationAction(id, Number(req.user.id), 'settings_updated', {
    membersCanInvite: !!invite,
    membersCanEditInfo: !!edit,
    membersCanStartCalls: !!calls
  });
  return res.json({
    updated: true,
    settings: {
      membersCanInvite: !!invite,
      membersCanEditInfo: !!edit,
      membersCanStartCalls: !!calls
    }
  });
});

app.post('/conversations/:id/avatar', auth, avatarUpload.single('file'), (req, res) => {
  const id = String(req.params.id);
  const me = db.prepare('SELECT role FROM conversation_members WHERE conversation_id=? AND user_id=?').get(id, Number(req.user.id));
  const group = db.prepare('SELECT is_group,avatar_url FROM conversations WHERE id=?').get(id);
  if (!group || !group.is_group) return res.status(404).json({ error: 'Группа не найдена.' });
  if (!me || me.role !== 'owner') return res.status(403).json({ error: 'Аватар группы может менять только владелец.' });
  if (!req.file) return res.status(400).json({ error: 'Файл не получен.' });
  const b = req.file.buffer;
  let ext = null;
  if (b.length >= 3 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff) ext = 'jpg';
  else if (b.length >= 8 && b.subarray(0, 8).equals(Buffer.from([137,80,78,71,13,10,26,10]))) ext = 'png';
  else if (b.length >= 12 && b.toString('ascii', 0, 4) === 'RIFF' && b.toString('ascii', 8, 12) === 'WEBP') ext = 'webp';
  if (!ext) return res.status(400).json({ error: 'Поддерживаются только JPEG, PNG и WebP.' });
  const filename = `group_${crypto.randomUUID()}.${ext}`;
  const avatarUrl = `/profile/avatar/${filename}`;
  const target = path.join(AVATAR_DIR, filename);
  try {
    fs.writeFileSync(target, b, { flag: 'wx' });
    db.prepare('UPDATE conversations SET avatar_url=?,updated_at=? WHERE id=?').run(avatarUrl, Date.now(), id);
    logConversationAction(id, Number(req.user.id), 'avatar_updated', {});
    if (group.avatar_url?.startsWith('/profile/avatar/')) {
      const oldName = group.avatar_url.slice('/profile/avatar/'.length);
      if (oldName.startsWith('group_') && path.basename(oldName) === oldName) fs.unlink(path.join(AVATAR_DIR, oldName), () => {});
    }
    return res.json({ avatarUrl });
  } catch (e) {
    fs.unlink(target, () => {});
    console.error('[GROUP AVATAR] Upload failed:', e.message);
    return res.status(500).json({ error: 'Не удалось сохранить аватар группы.' });
  }
});

app.get('/conversations/:id/actions', auth, (req, res) => {
  const id = String(req.params.id);
  if (!isMember(id, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к группе.' });
  const rows = db.prepare(`SELECT a.id,a.action,a.details_json,a.created_at,u.username,u.display_name
    FROM conversation_actions a LEFT JOIN users u ON u.id=a.actor_id
    WHERE a.conversation_id=? ORDER BY a.created_at DESC LIMIT 50`).all(id);
  return res.json({ actions: rows.map(a => ({ id:a.id, action:a.action, details:JSON.parse(a.details_json || '{}'), createdAt:a.created_at, actorName:a.display_name || a.username || 'Система' })) });
});

app.delete('/conversations/:id/members/me', auth, (req, res) => {
  const id = String(req.params.id);
  const me = db.prepare('SELECT role FROM conversation_members WHERE conversation_id=? AND user_id=?').get(id, Number(req.user.id));
  const group = db.prepare('SELECT is_group FROM conversations WHERE id=?').get(id);
  if (!group || !group.is_group) return res.status(404).json({ error: 'Группа не найдена.' });
  if (!me) return res.status(404).json({ error: 'Вы уже не состоите в группе.' });
  if (me.role === 'owner') {
    const successor = db.prepare(`SELECT user_id FROM conversation_members WHERE conversation_id=? AND user_id<>?
      ORDER BY CASE role WHEN 'admin' THEN 0 ELSE 1 END,joined_at LIMIT 1`).get(id, Number(req.user.id));
    if (successor) {
      const transfer = db.transaction(() => {
        db.prepare("UPDATE conversation_members SET role='owner' WHERE conversation_id=? AND user_id=?").run(id, Number(successor.user_id));
        db.prepare('DELETE FROM conversation_members WHERE conversation_id=? AND user_id=?').run(id, Number(req.user.id));
      });
      transfer();
      logConversationAction(id, Number(req.user.id), 'ownership_transferred', { newOwnerId: Number(successor.user_id) });
      logConversationAction(id, Number(req.user.id), 'member_left', {});
      return res.json({ left: true, newOwnerId: Number(successor.user_id) });
    }
    db.prepare('DELETE FROM conversations WHERE id=?').run(id);
    return res.json({ left: true, deleted: true });
  }
  db.prepare('DELETE FROM conversation_members WHERE conversation_id=? AND user_id=?').run(id, Number(req.user.id));
  logConversationAction(id, Number(req.user.id), 'member_left', {});
  return res.json({ left: true });
});

app.post('/conversations/:id/members', auth, (req, res) => {
  const id = String(req.params.id);
  const me = db.prepare('SELECT role FROM conversation_members WHERE conversation_id=? AND user_id=?').get(id, Number(req.user.id));
  const conversation = db.prepare('SELECT is_group FROM conversations WHERE id=?').get(id);
  if (!conversation || !conversation.is_group) return res.status(404).json({ error: 'Группа не найдена.' });
  if (!me || (!['owner','admin'].includes(me.role) && !db.prepare('SELECT members_can_invite FROM conversations WHERE id=?').get(id)?.members_can_invite)) return res.status(403).json({ error: 'Добавлять участников запрещено настройками группы.' });
  const userId = Number(req.body.userId);
  if (!Number.isInteger(userId) || userId <= 0) return res.status(400).json({ error: 'Некорректный пользователь.' });
  const user = db.prepare('SELECT id,username FROM users WHERE id=?').get(userId);
  if (!user) return res.status(404).json({ error: 'Пользователь не найден.' });
  const now = Date.now();
  db.prepare("INSERT OR IGNORE INTO conversation_members(conversation_id,user_id,joined_at,role) VALUES(?,?,?,'member')").run(id,userId,now);
  db.prepare('UPDATE conversations SET updated_at=? WHERE id=?').run(now,id);
  logConversationAction(id, Number(req.user.id), 'member_added', { userId });
  sendToUser(userId, { type: 'conversation', conversation: { id, isGroup: true, title: db.prepare('SELECT title FROM conversations WHERE id=?').get(id).title, memberCount: db.prepare('SELECT COUNT(*) AS n FROM conversation_members WHERE conversation_id=?').get(id).n, updatedAt: now } });
  return res.status(201).json({ member: { id: Number(user.id), username: user.username, role: 'member' } });
});

app.post('/conversations/direct/:userId', auth, (req, res) => {
  const peerId = Number(req.params.userId);
  if (!Number.isInteger(peerId) || peerId <= 0 || peerId === Number(req.user.id)) return res.status(400).json({ error: 'Некорректный пользователь.' });
  const peer = db.prepare('SELECT id,username FROM users WHERE id=?').get(peerId);
  if (!peer) return res.status(404).json({ error: 'Пользователь не найден.' });
  const a = Math.min(Number(req.user.id), peerId), b = Math.max(Number(req.user.id), peerId);
  const conversationId = `dm_${a}_${b}`;
  const now = Date.now();
  const tx = db.transaction(() => {
    db.prepare('INSERT OR IGNORE INTO conversations(id,is_group,title,created_at,updated_at) VALUES(?,0,NULL,?,?)').run(conversationId, now, now);
    const add = db.prepare('INSERT OR IGNORE INTO conversation_members(conversation_id,user_id,joined_at) VALUES(?,?,?)');
    add.run(conversationId, a, now); add.run(conversationId, b, now);
  });
  tx();
  return res.json({ conversation: { id: conversationId, isGroup: false, title: peer.username, peerId, peerUsername: peer.username, lastMessage: '', updatedAt: now } });
});

app.post('/media/upload', auth, upload.single('file'), (req, res) => {
  const file = req.file;
  const conversationId = String(req.body.conversationId || '').trim();
  const mediaType = String(req.body.mediaType || '').trim();
  if (!file) return res.status(400).json({ error: 'Файл не получен.' });
  if (!['voice', 'circle'].includes(mediaType)) { fs.unlink(file.path, () => {}); return res.status(400).json({ error: 'Неизвестный тип медиа.' }); }
  if (!isMember(conversationId, Number(req.user.id))) { fs.unlink(file.path, () => {}); return res.status(403).json({ error: 'Нет доступа к этому чату.' }); }
  const id = crypto.randomUUID();
  const ext = path.extname(file.originalname || '').slice(0, 12);
  const filename = `${id}${ext}`;
  const target = path.join(MEDIA_DIR, filename);
  try {
    fs.renameSync(file.path, target);
    db.prepare('INSERT INTO media(id,owner_id,conversation_id,filename,mime_type,media_type,size,created_at) VALUES(?,?,?,?,?,?,?,?)')
      .run(id, Number(req.user.id), conversationId, filename, file.mimetype || 'application/octet-stream', mediaType, file.size, Date.now());
    return res.status(201).json({ id, mediaType, size: file.size });
  } catch (e) { fs.unlink(target, () => {}); return res.status(500).json({ error: 'Не удалось сохранить медиа.' }); }
});
app.get('/media/:id', auth, (req, res) => {
  const row = db.prepare('SELECT * FROM media WHERE id=?').get(String(req.params.id));
  if (!row) return res.status(404).json({ error: 'Медиа не найдено.' });
  if (!isMember(row.conversation_id, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к этому медиа.' });
  res.setHeader('Content-Type', row.mime_type);
  res.setHeader('Content-Length', row.size);
  res.setHeader('Cache-Control', 'private, no-store');
  return res.sendFile(path.join(MEDIA_DIR, row.filename));
});

app.post('/messages', auth, (req, res) => {
  const clientId = String(req.body.clientId || '').trim();
  const conversationId = String(req.body.conversationId || '').trim();
  const body = String(req.body.body || '');
  const messageType = String(req.body.messageType || 'text');
  const replyTo = req.body.replyTo == null ? null : String(req.body.replyTo);
  if (!['text', 'voice', 'circle'].includes(messageType)) return res.status(400).json({ error: 'Неизвестный тип сообщения.' });
  if (!clientId || clientId.length > 128 || !conversationId || body.trim().length === 0 || body.length > MAX_MESSAGE_LENGTH) {
    return res.status(400).json({ error: `Сообщение должно содержать текст до ${MAX_MESSAGE_LENGTH} символов.` });
  }
  if (!isMember(conversationId, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к этому чату.' });
  const existing = db.prepare('SELECT * FROM messages WHERE client_id=?').get(clientId);
  if (existing) {
    if (Number(existing.sender_id) !== Number(req.user.id)) return res.status(409).json({ error: 'clientId уже используется.' });
    return res.json({ duplicate: true, message: messageDto(existing) });
  }
  const conversation = db.prepare('SELECT is_group FROM conversations WHERE id=?').get(conversationId);
  const members = db.prepare('SELECT user_id FROM conversation_members WHERE conversation_id=?').all(conversationId);
  const recipients = members.filter(m => Number(m.user_id) !== Number(req.user.id));
  if (!recipients.length && !Number(conversation?.is_group)) return res.status(400).json({ error: 'В личном чате не найден собеседник.' });
  if (replyTo) {
    const parent = db.prepare('SELECT id, conversation_id, deleted_at FROM messages WHERE id=?').get(Number(replyTo));
    if (!parent || parent.conversation_id !== conversationId || parent.deleted_at) return res.status(400).json({ error: 'Сообщение для ответа недоступно.' });
  }
  const rawAttachmentId = req.body.attachmentId;
  const attachmentId = rawAttachmentId == null || rawAttachmentId === ''
    ? null
    : String(rawAttachmentId).trim();

  if (messageType === 'text' && attachmentId) {
    return res.status(400).json({ error: 'Текстовое сообщение не должно содержать вложение.' });
  }

  if (messageType !== 'text' && !attachmentId) {
    return res.status(400).json({ error: 'Для медиа-сообщения требуется вложение.' });
  }

  if (attachmentId) {
    if (attachmentId.length > 128) {
      return res.status(400).json({ error: 'Некорректный идентификатор вложения.' });
    }

    const media = db.prepare(
      'SELECT id, owner_id, conversation_id, media_type FROM media WHERE id=?'
    ).get(attachmentId);

    if (!media) {
      return res.status(404).json({ error: 'Вложение не найдено.' });
    }

    if (
      Number(media.owner_id) !== Number(req.user.id) ||
      media.conversation_id !== conversationId
    ) {
      return res.status(403).json({ error: 'Нет доступа к этому вложению.' });
    }

    if (media.media_type !== messageType) {
      return res.status(400).json({ error: 'Тип вложения не совпадает с типом сообщения.' });
    }
  }

  const createdAt = Number(req.body.createdAt) || Date.now();
  const ttl = Math.max(0, Math.min(32, Number(req.body.ttl) || 8));
  const hopCount = Math.max(0, Math.min(32, Number(req.body.hopCount) || 0));
  const recipientValue = conversation.is_group ? 'group' : String(recipients[0].user_id);
  const r = db.prepare(`INSERT INTO messages(client_id,sender_id,recipient_id,conversation_id,body,created_at,ttl,hop_count,encrypted,attachment_id,message_type,reply_to) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)`).run(
    clientId, Number(req.user.id), recipientValue, conversationId, body, createdAt, ttl, hopCount, req.body.encrypted ? 1 : 0, attachmentId, messageType, replyTo
  );
  db.prepare('UPDATE conversations SET updated_at=? WHERE id=?').run(Date.now(), conversationId);
  const message = messageDto(db.prepare('SELECT * FROM messages WHERE id=?').get(r.lastInsertRowid));
  for (const recipient of recipients) {
    sendToUser(recipient.user_id, { type: 'message', message });
    const sender = db.prepare('SELECT display_name,username FROM users WHERE id=?').get(Number(req.user.id));
    const muted = db.prepare('SELECT 1 FROM muted_users WHERE user_id=? AND muted_user_id=?')
      .get(Number(recipient.user_id), Number(req.user.id));
    if (!muted) sendPush(recipient.user_id, { title: sender.display_name || sender.username, body: 'Новое сообщение', data: { kind: 'message', conversationId, messageId: message.id, senderId: Number(req.user.id) }, channelId: 'messages' });
  }
  return res.status(201).json({ message });
});


// Edit a message. Only its author can edit; ciphertext is treated as opaque server data.
app.patch('/messages/:messageId', auth, (req, res) => {
  const messageId = Number(req.params.messageId);
  const body = String(req.body.body || '');
  if (!Number.isInteger(messageId) || messageId <= 0 || !body.trim() || body.length > MAX_MESSAGE_LENGTH) {
    return res.status(400).json({ error: 'Некорректное содержимое сообщения.' });
  }
  const row = db.prepare('SELECT * FROM messages WHERE id=?').get(messageId);
  if (!row) return res.status(404).json({ error: 'Сообщение не найдено.' });
  if (Number(row.sender_id) !== Number(req.user.id)) return res.status(403).json({ error: 'Можно изменять только свои сообщения.' });
  if (!isMember(row.conversation_id, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к этому чату.' });
  if (row.deleted_at) return res.status(409).json({ error: 'Удалённое сообщение нельзя изменить.' });
  if (row.message_type !== 'text') return res.status(400).json({ error: 'Можно редактировать только текстовые сообщения.' });
  const now = Date.now();
  db.prepare('UPDATE messages SET body=?,edited_at=? WHERE id=?').run(body, now, messageId);
  const updated = messageDto(db.prepare('SELECT * FROM messages WHERE id=?').get(messageId));
  const members = db.prepare('SELECT user_id FROM conversation_members WHERE conversation_id=?').all(row.conversation_id);
  for (const member of members) sendToUser(member.user_id, { type: 'message_updated', message: updated });
  return res.json({ message: updated });
});

// Soft-delete a message for all participants. The row remains for stable history ordering.
app.delete('/messages/:messageId', auth, (req, res) => {
  const messageId = Number(req.params.messageId);
  if (!Number.isInteger(messageId) || messageId <= 0) return res.status(400).json({ error: 'Некорректный ID сообщения.' });
  const row = db.prepare('SELECT * FROM messages WHERE id=?').get(messageId);
  if (!row) return res.status(404).json({ error: 'Сообщение не найдено.' });
  if (Number(row.sender_id) !== Number(req.user.id)) return res.status(403).json({ error: 'Можно удалять только свои сообщения.' });
  if (!isMember(row.conversation_id, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к этому чату.' });
  if (!row.deleted_at) {
    const now = Date.now();
    db.prepare("UPDATE messages SET body='',deleted_at=?,edited_at=NULL,attachment_id=NULL WHERE id=?").run(now, messageId);
  }
  const updated = messageDto(db.prepare('SELECT * FROM messages WHERE id=?').get(messageId));
  const members = db.prepare('SELECT user_id FROM conversation_members WHERE conversation_id=?').all(row.conversation_id);
  for (const member of members) sendToUser(member.user_id, { type: 'message_deleted', message: updated });
  return res.json({ message: updated });
});

// Reactions are per-user and idempotent. Emoji strings are stored as text, never interpreted as markup.
app.post('/messages/:messageId/reactions', auth, (req, res) => {
  const messageId = Number(req.params.messageId);
  const emoji = String(req.body.emoji || '').trim();
  if (!Number.isInteger(messageId) || messageId <= 0 || !emoji || [...emoji].length > 8) {
    return res.status(400).json({ error: 'Некорректная реакция.' });
  }
  const row = db.prepare('SELECT * FROM messages WHERE id=?').get(messageId);
  if (!row || row.deleted_at) return res.status(404).json({ error: 'Сообщение недоступно.' });
  if (!isMember(row.conversation_id, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к этому чату.' });
  db.prepare('INSERT OR IGNORE INTO message_reactions(message_id,user_id,emoji,created_at) VALUES(?,?,?,?)')
    .run(messageId, Number(req.user.id), emoji, Date.now());
  const reactions = db.prepare(`SELECT mr.emoji,mr.user_id AS userId,u.username
    FROM message_reactions mr JOIN users u ON u.id=mr.user_id
    WHERE mr.message_id=? ORDER BY mr.created_at ASC`).all(messageId);
  const event = { type: 'message_reactions', messageId, conversationId: row.conversation_id, reactions };
  const members = db.prepare('SELECT user_id FROM conversation_members WHERE conversation_id=?').all(row.conversation_id);
  for (const member of members) sendToUser(member.user_id, event);
  return res.json({ reactions });
});

app.delete('/messages/:messageId/reactions', auth, (req, res) => {
  const messageId = Number(req.params.messageId);
  const emoji = String(req.body.emoji || '').trim();
  if (!Number.isInteger(messageId) || messageId <= 0 || !emoji) return res.status(400).json({ error: 'Некорректная реакция.' });
  const row = db.prepare('SELECT * FROM messages WHERE id=?').get(messageId);
  if (!row) return res.status(404).json({ error: 'Сообщение не найдено.' });
  if (!isMember(row.conversation_id, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к этому чату.' });
  db.prepare('DELETE FROM message_reactions WHERE message_id=? AND user_id=? AND emoji=?')
    .run(messageId, Number(req.user.id), emoji);
  const reactions = db.prepare(`SELECT mr.emoji,mr.user_id AS userId,u.username
    FROM message_reactions mr JOIN users u ON u.id=mr.user_id
    WHERE mr.message_id=? ORDER BY mr.created_at ASC`).all(messageId);
  const event = { type: 'message_reactions', messageId, conversationId: row.conversation_id, reactions };
  const members = db.prepare('SELECT user_id FROM conversation_members WHERE conversation_id=?').all(row.conversation_id);
  for (const member of members) sendToUser(member.user_id, event);
  return res.json({ reactions });
});

app.get('/messages/:conversationId', auth, (req, res) => {
  const conversationId = String(req.params.conversationId);
  if (!isMember(conversationId, Number(req.user.id))) return res.status(403).json({ error: 'Нет доступа к этому чату.' });
  const rows = db.prepare(`
    SELECT * FROM (
      SELECT * FROM messages
      WHERE conversation_id=?
      ORDER BY created_at DESC,id DESC
      LIMIT 1000
    )
    ORDER BY created_at ASC,id ASC
  `).all(conversationId);

  return res.json({ messages: rows.map(messageDto) });
});

wss.on('connection', (socket, request) => {
  const url = new URL(request.url, `http://localhost:${PORT}`);
  const token = url.searchParams.get('token');
  if (!token) return socket.close(1008, 'token required');
  let user;
  try { user = jwt.verify(token, SECRET); } catch { return socket.close(1008, 'invalid token'); }
  const key = String(user.id);
  if (!sockets.has(key)) sockets.set(key, new Set());
  sockets.get(key).add(socket);
  socket.send(JSON.stringify({ type: 'connected', userId: user.id, version: '1.5.0' }));
  socket.on('message', raw => {
    try {
      const data = JSON.parse(raw.toString());
      if (data.type === 'ping') socket.send(JSON.stringify({ type: 'pong', at: Date.now() }));
      if (data.type === 'call_signal') {
        const callId = String(data.callId || '');
        const call = db.prepare('SELECT * FROM calls WHERE id=?').get(callId);
        if (!call || !['ringing','active'].includes(call.status)) return;
        const senderId = Number(user.id);
        if (![Number(call.caller_id), Number(call.callee_id)].includes(senderId)) return;
        const targetId = senderId === Number(call.caller_id) ? Number(call.callee_id) : Number(call.caller_id);
        const signal = data.signal;
        const allowedSignalTypes = [
          'call_offer',
          'call_answer_sdp',
          'call_ice',
          'call_media_state'
        ];

        if (!signal || typeof signal !== 'object' || Array.isArray(signal)) return;
        if (!allowedSignalTypes.includes(signal.type)) return;

        const payload = signal.payload;
        if (!payload || typeof payload !== 'object' || Array.isArray(payload)) return;

        let serialized;
        try {
          serialized = JSON.stringify(signal);
        } catch (_) {
          return;
        }

        if (!serialized || Buffer.byteLength(serialized, 'utf8') > 65536) return;

        sendToUser(targetId, {
          type: 'call_signal',
          callId,
          fromUserId: senderId,
          signal
        });
      }
    } catch (_) {}
  });
  socket.on('close', () => {
    const set = sockets.get(key);
    if (set) { set.delete(socket); if (set.size === 0) sockets.delete(key); }
  });
});

app.use((err, _req, res, _next) => {
  console.error('Unhandled server error:', err);
  if (!res.headersSent) res.status(500).json({ error: 'Внутренняя ошибка сервера.' });
});
server.listen(PORT, HOST, () => console.log(`связЬ server listening on ${HOST}:${PORT}`));
