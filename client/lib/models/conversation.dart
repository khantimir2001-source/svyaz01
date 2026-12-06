class SvyazConversation {
  final String id;
  final String title;
  final bool group;
  final DateTime updatedAt;
  final int unread;

  const SvyazConversation({
    required this.id,
    required this.title,
    required this.group,
    required this.updatedAt,
    this.unread = 0,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'is_group': group ? 1 : 0,
        'updated_at': updatedAt.millisecondsSinceEpoch,
        'unread': unread,
      };

  factory SvyazConversation.fromMap(Map<String, dynamic> m) =>
      SvyazConversation(
        id: m['id'] as String,
        title: m['title'] as String,
        group: (m['is_group'] as int? ?? 0) == 1,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(m['updated_at'] as int),
        unread: m['unread'] as int? ?? 0,
      );
}
