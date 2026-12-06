import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../models/message.dart';

class LocalDatabase {
  LocalDatabase._();
  static final instance = LocalDatabase._();
  Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    final root = await getDatabasesPath();
    _db = await openDatabase(
      join(root, 'svyaz_v1.db'),
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE conversations(
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            is_group INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            unread INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE messages(
            id TEXT PRIMARY KEY,
            server_id TEXT,
            conversation_id TEXT NOT NULL,
            sender_id TEXT NOT NULL,
            recipient_id TEXT NOT NULL,
            body TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            status TEXT NOT NULL,
            transport TEXT NOT NULL,
            ttl INTEGER NOT NULL,
            hop_count INTEGER NOT NULL,
            encrypted INTEGER NOT NULL,
            attachment_id TEXT,
            message_type TEXT NOT NULL DEFAULT 'text',
            edited_at INTEGER,
            deleted_at INTEGER,
            reply_to TEXT,
            reactions_json TEXT NOT NULL DEFAULT '[]'
          )
        ''');
        await db.execute('''
          CREATE TABLE outbox(
            message_id TEXT PRIMARY KEY,
            attempts INTEGER NOT NULL DEFAULT 0,
            next_attempt INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE seen_messages(
            message_id TEXT PRIMARY KEY,
            seen_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE settings(
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
      },
      onOpen: (db) async {
        final columns = await db.rawQuery('PRAGMA table_info(messages)');
        if (!columns.any((c) => c['name'] == 'message_type')) {
          await db.execute(
              "ALTER TABLE messages ADD COLUMN message_type TEXT NOT NULL DEFAULT 'text'");
        }
        if (!columns.any((c) => c['name'] == 'edited_at'))
          await db.execute('ALTER TABLE messages ADD COLUMN edited_at INTEGER');
        if (!columns.any((c) => c['name'] == 'deleted_at'))
          await db
              .execute('ALTER TABLE messages ADD COLUMN deleted_at INTEGER');
        if (!columns.any((c) => c['name'] == 'reply_to'))
          await db.execute('ALTER TABLE messages ADD COLUMN reply_to TEXT');
        if (!columns.any((c) => c['name'] == 'reactions_json'))
          await db.execute(
              "ALTER TABLE messages ADD COLUMN reactions_json TEXT NOT NULL DEFAULT '[]'");
      },
    );
    return _db!;
  }

  Future<void> saveMessage(SvyazMessage message) async {
    final d = await db;
    await d.insert(
      'messages',
      message.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<SvyazMessage?> message(String id) async {
    final d = await db;
    final rows = await d.query(
      'messages',
      where: 'id=?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : SvyazMessage.fromMap(rows.first);
  }

  Future<List<SvyazMessage>> messages(String conversationId) async {
    final d = await db;
    final rows = await d.query(
      'messages',
      where: 'conversation_id=?',
      whereArgs: [conversationId],
      orderBy: 'created_at ASC',
    );
    return rows.map(SvyazMessage.fromMap).toList();
  }

  Future<void> queue(String messageId) async {
    final d = await db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await d.insert(
      'outbox',
      {'message_id': messageId, 'attempts': 0, 'next_attempt': now},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<Map<String, dynamic>>> dueQueue() async {
    final d = await db;
    return d.query(
      'outbox',
      where: 'next_attempt <= ?',
      whereArgs: [DateTime.now().millisecondsSinceEpoch],
      orderBy: 'next_attempt ASC',
    );
  }

  Future<void> removeQueue(String id) async {
    final d = await db;
    await d.delete('outbox', where: 'message_id=?', whereArgs: [id]);
  }

  Future<void> retry(String id, int attempts) async {
    final d = await db;
    final seconds = 1 << attempts.clamp(0, 6);
    await d.update(
      'outbox',
      {
        'attempts': attempts,
        'next_attempt': DateTime.now()
            .add(Duration(seconds: seconds))
            .millisecondsSinceEpoch,
      },
      where: 'message_id=?',
      whereArgs: [id],
    );
  }

  Future<void> status(String id, MessageStatus status) async {
    final d = await db;
    await d.update(
      'messages',
      {'status': status.name},
      where: 'id=?',
      whereArgs: [id],
    );
  }

  Future<bool> seen(String id) async {
    final d = await db;
    return (await d.query(
      'seen_messages',
      where: 'message_id=?',
      whereArgs: [id],
      limit: 1,
    ))
        .isNotEmpty;
  }

  Future<void> markSeen(String id) async {
    final d = await db;
    await d.insert(
      'seen_messages',
      {'message_id': id, 'seen_at': DateTime.now().millisecondsSinceEpoch},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<void> setting(String key, String value) async {
    final d = await db;
    await d.insert(
      'settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> getSetting(String key) async {
    final d = await db;
    final rows = await d.query(
      'settings',
      where: 'key=?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String;
  }
}
