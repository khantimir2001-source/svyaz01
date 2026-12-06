import 'dart:async';
import 'package:flutter/material.dart';
import '../network/network_service.dart';

class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});
  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>> _users = [];
  bool _loading = false;
  String? _error;
  String _query = '';
  Future<void> _search(String value) async {
    final q = value.trim();
    _debounce?.cancel();
    setState(() {
      _query = q;
      _users = [];
      _error = null;
      _loading = q.length >= 2;
    });
    if (q.length < 2) return;
    _debounce = Timer(const Duration(milliseconds: 350), () => _perform(q));
  }

  Future<void> _perform(String q) async {
    if (!mounted || q != _query) return;
    try {
      final users = await NetworkService.instance.searchUsers(q);
      if (!mounted || q != _query) return;
      setState(() {
        _users = users;
        _loading = false;
      });
    } catch (e) {
      if (mounted && q == _query)
        setState(() {
          _error = e.toString();
          _loading = false;
        });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Найти пользователя')),
        body: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              TextField(
                  controller: _controller,
                  onChanged: _search,
                  decoration: InputDecoration(
                      hintText: 'Имя пользователя',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () {
                            _controller.clear();
                            _search('');
                          }),
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16)))),
              const SizedBox(height: 12),
              Expanded(child: _buildResults()),
            ])),
      );
  Widget _buildResults() {
    if (_query.length < 2)
      return const Center(child: Text('Введите минимум 2 символа'));
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null)
      return Center(child: Text(_error!, textAlign: TextAlign.center));
    if (_users.isEmpty)
      return const Center(child: Text('Пользователи не найдены'));
    return ListView.separated(
        itemCount: _users.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, i) {
          final user = _users[i];
          final name = user['username']?.toString() ?? 'Пользователь';
          return ListTile(
              leading: CircleAvatar(
                  child: Text(name.isEmpty ? '?' : name[0].toUpperCase())),
              title: Text(name),
              subtitle: Text('ID: ${user['id']}'),
              trailing: const Icon(Icons.chat_bubble_outline),
              onTap: () => Navigator.of(context).pop(user));
        });
  }
}
