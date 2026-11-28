const Database = require('better-sqlite3');
const fs = require('fs');
const path = require('path');

const dir = path.join(__dirname, 'data');
fs.mkdirSync(dir, { recursive: true });
const db = new Database(path.join(dir, 'svyaz.sqlite'));
db.pragma('journal_mode = WAL');
db.pragma('foreign_keys = ON');
db.exec(`
CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  username TEXT NOT NULL UNIQUE COLLATE NOCASE,
  password_hash TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  last_seen_at INTEGER
);
CREATE TABLE IF NOT EXISTS conversations (
  id TEXT PRIMARY KEY,
  is_group INTEGER NOT NULL DEFAULT 0,
  title TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS conversation_members (
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  joined_at INTEGER NOT NULL,
  role TEXT NOT NULL DEFAULT 'member',
  PRIMARY KEY (conversation_id, user_id)
);
CREATE TABLE IF NOT EXISTS messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  client_id TEXT NOT NULL UNIQUE,
  sender_id INTEGER NOT NULL REFERENCES users(id),
  recipient_id TEXT NOT NULL,
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  body TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  ttl INTEGER NOT NULL DEFAULT 8,
  hop_count INTEGER NOT NULL DEFAULT 0,
  encrypted INTEGER NOT NULL DEFAULT 0,
  attachment_id TEXT
);
CREATE TABLE IF NOT EXISTS media (
  id TEXT PRIMARY KEY,
  owner_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  filename TEXT NOT NULL,
  mime_type TEXT NOT NULL,
  media_type TEXT NOT NULL,
  size INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  user_id INTEGER REFERENCES users(id) ON DELETE CASCADE,
  public_key TEXT,
  signing_public_key TEXT,
  last_seen INTEGER,
  created_at INTEGER
);
CREATE INDEX IF NOT EXISTS messages_conv ON messages(conversation_id, created_at);
CREATE INDEX IF NOT EXISTS messages_recipient ON messages(recipient_id, created_at);
`);

// Additive crypto-device migrations.
const deviceColumns = new Set(db.prepare('PRAGMA table_info(devices)').all().map(c => c.name));
if (!deviceColumns.has('signing_public_key')) db.exec('ALTER TABLE devices ADD COLUMN signing_public_key TEXT');
if (!deviceColumns.has('created_at')) db.exec('ALTER TABLE devices ADD COLUMN created_at INTEGER');
db.exec('CREATE INDEX IF NOT EXISTS devices_user ON devices(user_id)');

// Small additive migrations for databases created by earlier project archives.
const messageColumns = new Set(db.prepare('PRAGMA table_info(messages)').all().map(c => c.name));
if (!messageColumns.has('encrypted')) db.exec('ALTER TABLE messages ADD COLUMN encrypted INTEGER NOT NULL DEFAULT 0');
if (!messageColumns.has('attachment_id')) db.exec('ALTER TABLE messages ADD COLUMN attachment_id TEXT');
if (!messageColumns.has('message_type')) db.exec("ALTER TABLE messages ADD COLUMN message_type TEXT NOT NULL DEFAULT 'text'");
const memberColumns = new Set(db.prepare('PRAGMA table_info(conversation_members)').all().map(c => c.name));
if (!memberColumns.has('role')) db.exec("ALTER TABLE conversation_members ADD COLUMN role TEXT NOT NULL DEFAULT 'member'");
const userColumns = new Set(db.prepare('PRAGMA table_info(users)').all().map(c => c.name));
if (!userColumns.has('last_seen_at')) db.exec('ALTER TABLE users ADD COLUMN last_seen_at INTEGER');
module.exports = db;


// Stage 4 additive migrations: profiles, message actions and reactions.
const stage4UserColumns = new Set(db.prepare('PRAGMA table_info(users)').all().map(c => c.name));
if (!stage4UserColumns.has('display_name')) db.exec('ALTER TABLE users ADD COLUMN display_name TEXT');
if (!stage4UserColumns.has('about')) db.exec('ALTER TABLE users ADD COLUMN about TEXT');
if (!stage4UserColumns.has('avatar_url')) db.exec('ALTER TABLE users ADD COLUMN avatar_url TEXT');

const stage4MessageColumns = new Set(db.prepare('PRAGMA table_info(messages)').all().map(c => c.name));
if (!stage4MessageColumns.has('edited_at')) db.exec('ALTER TABLE messages ADD COLUMN edited_at INTEGER');
if (!stage4MessageColumns.has('deleted_at')) db.exec('ALTER TABLE messages ADD COLUMN deleted_at INTEGER');
if (!stage4MessageColumns.has('reply_to')) db.exec('ALTER TABLE messages ADD COLUMN reply_to TEXT');

db.exec(`
CREATE TABLE IF NOT EXISTS message_reactions (
  message_id INTEGER NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  emoji TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (message_id, user_id, emoji)
);
CREATE INDEX IF NOT EXISTS message_reactions_message ON message_reactions(message_id);
`);


// Push devices and call history/signaling metadata. Additive migrations only.
db.exec(`
CREATE TABLE IF NOT EXISTS push_tokens (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token TEXT NOT NULL UNIQUE,
  platform TEXT NOT NULL DEFAULT 'android',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS push_tokens_user ON push_tokens(user_id);
CREATE TABLE IF NOT EXISTS calls (
  id TEXT PRIMARY KEY,
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  caller_id INTEGER NOT NULL REFERENCES users(id),
  callee_id INTEGER NOT NULL REFERENCES users(id),
  call_type TEXT NOT NULL CHECK(call_type IN ('audio','video','screen')),
  status TEXT NOT NULL DEFAULT 'ringing',
  created_at INTEGER NOT NULL,
  answered_at INTEGER,
  ended_at INTEGER
);
CREATE INDEX IF NOT EXISTS calls_conversation_created ON calls(conversation_id, created_at DESC);
CREATE INDEX IF NOT EXISTS calls_callee_status ON calls(callee_id, status);
`);


// Per-account notification mutes. This affects push notifications only; message delivery remains intact.
db.exec(`
CREATE TABLE IF NOT EXISTS muted_users (
  user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  muted_user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, muted_user_id),
  CHECK (user_id <> muted_user_id)
);
CREATE INDEX IF NOT EXISTS muted_users_muted ON muted_users(muted_user_id);
`);

// Group profile, permission and audit metadata. All migrations are additive.
const conversationColumns = new Set(db.prepare('PRAGMA table_info(conversations)').all().map(c => c.name));
if (!conversationColumns.has('description')) db.exec('ALTER TABLE conversations ADD COLUMN description TEXT');
if (!conversationColumns.has('avatar_url')) db.exec('ALTER TABLE conversations ADD COLUMN avatar_url TEXT');
if (!conversationColumns.has('members_can_invite')) db.exec('ALTER TABLE conversations ADD COLUMN members_can_invite INTEGER NOT NULL DEFAULT 0');
if (!conversationColumns.has('members_can_edit_info')) db.exec('ALTER TABLE conversations ADD COLUMN members_can_edit_info INTEGER NOT NULL DEFAULT 0');
if (!conversationColumns.has('members_can_start_calls')) db.exec('ALTER TABLE conversations ADD COLUMN members_can_start_calls INTEGER NOT NULL DEFAULT 1');
db.exec(`
CREATE TABLE IF NOT EXISTS conversation_actions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  actor_id INTEGER REFERENCES users(id) ON DELETE SET NULL,
  action TEXT NOT NULL,
  details_json TEXT NOT NULL DEFAULT '{}',
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS conversation_actions_recent ON conversation_actions(conversation_id, created_at DESC);
`);


// Optional account contacts. They are not verified in 1.5.0; username remains the public ID.
const contactColumns = new Set(db.prepare('PRAGMA table_info(users)').all().map(c => c.name));
if (!contactColumns.has('email')) db.exec('ALTER TABLE users ADD COLUMN email TEXT');
if (!contactColumns.has('phone')) db.exec('ALTER TABLE users ADD COLUMN phone TEXT');
db.exec(`
CREATE UNIQUE INDEX IF NOT EXISTS users_email_unique ON users(email COLLATE NOCASE) WHERE email IS NOT NULL AND email <> '';
CREATE UNIQUE INDEX IF NOT EXISTS users_phone_unique ON users(phone) WHERE phone IS NOT NULL AND phone <> '';
`);
