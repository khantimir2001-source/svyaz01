import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../network/network_service.dart';

class DeviceVerificationScreen extends StatefulWidget {
  const DeviceVerificationScreen({
    super.key,
    required this.conversation,
    required this.currentUserId,
  });

  final Map<String, dynamic> conversation;
  final int currentUserId;

  @override
  State<DeviceVerificationScreen> createState() =>
      _DeviceVerificationScreenState();
}

class _DeviceVerificationScreenState
    extends State<DeviceVerificationScreen> {
  final _network = NetworkService.instance;
  bool _loading = true;
  String? _error;
  List<_UserDevices> _users = const [];

  bool get _isGroup => widget.conversation['isGroup'] == true;
  String get _conversationId => '${widget.conversation['id']}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final users = <int>{widget.currentUserId};
      final names = <int, String>{widget.currentUserId: 'Это устройство'};
      if (_isGroup) {
        final members = await _network.groupMembers(_conversationId);
        for (final member in members) {
          final id = int.tryParse(
            '${member['id'] ?? member['userId'] ?? member['user_id'] ?? ''}',
          );
          if (id != null && id > 0) {
            users.add(id);
            names[id] = (member['username'] ?? member['name'] ?? 'Участник $id')
                .toString();
          }
        }
      } else {
        final peerId = int.tryParse(
          '${widget.conversation['peerId'] ?? ''}',
        );
        if (peerId != null && peerId > 0) {
          users.add(peerId);
          names[peerId] =
              (widget.conversation['peerUsername'] ?? 'Собеседник').toString();
        }
      }

      final result = <_UserDevices>[];
      for (final userId in users) {
        final devices = await _network.cryptoDevices(userId);
        result.add(_UserDevices(
          name: names[userId] ?? 'Участник $userId',
          devices: devices,
        ));
      }
      if (!mounted) return;
      setState(() {
        _users = result;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<String> _fingerprint(Map<String, dynamic> device) async {
    final encryption = base64Decode(
      '${device['encryptionPublicKey'] ?? ''}',
    );
    final signing = base64Decode(
      '${device['signingPublicKey'] ?? ''}',
    );
    final digest = await Sha256().hash([...encryption, ...signing]);
    final hex = digest.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    return List.generate(
      (hex.length / 8).ceil(),
      (index) => hex.substring(
        index * 8,
        (index * 8 + 8).clamp(0, hex.length).toInt(),
      ),
    ).join(' ');
  }

  Future<void> _copy(String fingerprint) async {
    await Clipboard.setData(ClipboardData(text: fingerprint));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Отпечаток скопирован')),
    );
  }

  Widget _deviceCard(Map<String, dynamic> device) {
    final deviceId = '${device['id'] ?? 'Неизвестное устройство'}';
    return FutureBuilder<String>(
      future: _fingerprint(device),
      builder: (context, snapshot) {
        final fingerprint = snapshot.data;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.devices_outlined),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        deviceId,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    const Icon(Icons.shield_outlined, color: Colors.amber),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'SHA-256 · ключ шифрования + ключ подписи',
                  style: TextStyle(fontSize: 11, color: Colors.white60),
                ),
                const SizedBox(height: 6),
                SelectableText(
                  snapshot.hasError
                      ? 'Не удалось вычислить отпечаток'
                      : fingerprint ?? 'Вычисление…',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    letterSpacing: 1.1,
                    height: 1.6,
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: fingerprint == null
                        ? null
                        : () => _copy(fingerprint),
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('Копировать'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Проверка устройств'),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _load,
                          child: const Text('Повторить'),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .secondaryContainer
                            .withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Text(
                        'Сравните отпечаток устройства собеседника с ним лично '
                        'через другой доверенный канал связи. Совпадение '
                        'подтверждает, что показанные ключи одинаковы. '
                        'Сам сервер не может гарантировать подлинность '
                        'первоначально полученного ключа.',
                        style: TextStyle(height: 1.4),
                      ),
                    ),
                    const SizedBox(height: 18),
                    for (final user in _users) ...[
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          user.name,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      if (user.devices.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 16),
                          child: Text(
                            'Нет зарегистрированных устройств.',
                            style: TextStyle(color: Colors.white60),
                          ),
                        )
                      else
                        for (final device in user.devices)
                          _deviceCard(device),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
    );
  }
}

class _UserDevices {
  const _UserDevices({
    required this.name,
    required this.devices,
  });

  final String name;
  final List<Map<String, dynamic>> devices;
}
