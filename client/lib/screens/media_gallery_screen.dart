import 'package:flutter/material.dart';
import '../core/palette.dart';
import '../network/network_service.dart';

class MediaGalleryScreen extends StatefulWidget {
  const MediaGalleryScreen({super.key, required this.conversationId});
  final String conversationId;
  @override
  State<MediaGalleryScreen> createState() => _MediaGalleryScreenState();
}

class _MediaGalleryScreenState extends State<MediaGalleryScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await NetworkService.instance
          .conversationMedia(widget.conversationId);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted)
        setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Медиа и файлы'), actions: [
        IconButton(onPressed: _load, icon: const Icon(Icons.refresh))
      ]),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text(_error!))
              : _items.isEmpty
                  ? const Center(child: Text('В этом чате пока нет вложений'))
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _items.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final item = _items[i];
                        final type = '${item['mediaType'] ?? 'file'}';
                        final icon = type == 'photo'
                            ? Icons.image_outlined
                            : type == 'video' || type == 'circle'
                                ? Icons.videocam_outlined
                                : type == 'voice'
                                    ? Icons.mic_none
                                    : Icons.insert_drive_file_outlined;
                        final size =
                            (((item['size'] as num?)?.toDouble() ?? 0) / 1024)
                                .toStringAsFixed(0);
                        final date = DateTime.fromMillisecondsSinceEpoch(
                            (item['createdAt'] as num?)?.toInt() ?? 0);
                        return ListTile(
                          leading: CircleAvatar(
                              backgroundColor: Pal.c(0xFF351322),
                              child:
                                  Icon(icon, color: Pal.c(0xFFD36A8D))),
                          title: Text(type == 'photo'
                              ? 'Фотография'
                              : type == 'video'
                                  ? 'Видео'
                                  : type == 'circle'
                                      ? 'Видеокружок'
                                      : type == 'voice'
                                          ? 'Голосовое сообщение'
                                          : 'Файл'),
                          subtitle: Text(
                              '$size КБ · ${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}'),
                        );
                      }));
}
