enum MessageStatus { pending, sending, sent, delivered, read, failed }

enum MessageTransport { local, internet, p2p, relay }

class SvyazMessage {
  final String id;
  final String? serverId;
  final String conversationId;
  final String senderId;
  final String recipientId;
  final String body;
  final DateTime createdAt;
  final MessageStatus status;
  final MessageTransport transport;
  final int ttl;
  final int hopCount;
  final bool encrypted;
  final String? attachmentId;
  final String messageType;
  final int? editedAt;
  final int? deletedAt;
  final String? replyTo;
  final List<Map<String, dynamic>> reactions;

  const SvyazMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.recipientId,
    required this.body,
    required this.createdAt,
    required this.status,
    required this.transport,
    this.serverId,
    this.ttl = 8,
    this.hopCount = 0,
    this.encrypted = false,
    this.attachmentId,
    this.messageType = 'text',
    this.editedAt,
    this.deletedAt,
    this.replyTo,
    this.reactions = const [],
  });

  SvyazMessage copyWith({
    String? id,
    String? serverId,
    String? conversationId,
    String? senderId,
    String? recipientId,
    String? body,
    DateTime? createdAt,
    MessageStatus? status,
    MessageTransport? transport,
    int? ttl,
    int? hopCount,
    bool? encrypted,
    String? attachmentId,
    String? messageType,
    int? editedAt,
    int? deletedAt,
    String? replyTo,
    List<Map<String, dynamic>>? reactions,
  }) =>
      SvyazMessage(
        id: id ?? this.id,
        serverId: serverId ?? this.serverId,
        conversationId: conversationId ?? this.conversationId,
        senderId: senderId ?? this.senderId,
        recipientId: recipientId ?? this.recipientId,
        body: body ?? this.body,
        createdAt: createdAt ?? this.createdAt,
        status: status ?? this.status,
        transport: transport ?? this.transport,
        ttl: ttl ?? this.ttl,
        hopCount: hopCount ?? this.hopCount,
        encrypted: encrypted ?? this.encrypted,
        attachmentId: attachmentId ?? this.attachmentId,
        messageType: messageType ?? this.messageType,
        editedAt: editedAt ?? this.editedAt,
        deletedAt: deletedAt ?? this.deletedAt,
        replyTo: replyTo ?? this.replyTo,
        reactions: reactions ?? this.reactions,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'server_id': serverId,
        'conversation_id': conversationId,
        'sender_id': senderId,
        'recipient_id': recipientId,
        'body': body,
        'created_at': createdAt.millisecondsSinceEpoch,
        'status': status.name,
        'transport': transport.name,
        'ttl': ttl,
        'hop_count': hopCount,
        'encrypted': encrypted ? 1 : 0,
        'attachment_id': attachmentId,
        'message_type': messageType,
        'edited_at': editedAt,
        'deleted_at': deletedAt,
        'reply_to': replyTo,
        'reactions_json':
            reactions.isEmpty ? '[]' : _encodeReactions(reactions),
      };

  factory SvyazMessage.fromMap(Map<String, dynamic> m) => SvyazMessage(
        id: m['id'] as String,
        serverId: m['server_id'] as String?,
        conversationId: m['conversation_id'] as String,
        senderId: m['sender_id'] as String,
        recipientId: m['recipient_id'] as String,
        body: m['body'] as String,
        createdAt: DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int),
        status: MessageStatus.values.firstWhere(
          (x) => x.name == m['status'],
          orElse: () => MessageStatus.pending,
        ),
        transport: MessageTransport.values.firstWhere(
          (x) => x.name == m['transport'],
          orElse: () => MessageTransport.local,
        ),
        ttl: m['ttl'] as int? ?? 8,
        hopCount: m['hop_count'] as int? ?? 0,
        encrypted: (m['encrypted'] as int? ?? 0) == 1,
        attachmentId: m['attachment_id'] as String?,
        messageType: m['message_type'] as String? ?? 'text',
        editedAt: m['edited_at'] as int?,
        deletedAt: m['deleted_at'] as int?,
        replyTo: m['reply_to'] as String?,
        reactions: _decodeReactions(m['reactions_json']),
      );
}

String _encodeReactions(List<Map<String, dynamic>> value) => value
    .map((e) => '${e['emoji']}|${e['userId']}|${e['username']}')
    .join('\n');
List<Map<String, dynamic>> _decodeReactions(dynamic raw) {
  if (raw == null) return [];

  final value = raw.toString().trim();

  if (value.isEmpty || value == '[]' || value == 'null') {
    return [];
  }

  return value.split('\n').where((x) => x.trim().isNotEmpty).map((x) {
    final parts = x.split('|');
    return <String, dynamic>{
      'emoji': parts[0],
      'userId': parts.length > 1 ? int.tryParse(parts[1]) : null,
      'username': parts.length > 2 ? parts[2] : '',
    };
  }).toList();
}
