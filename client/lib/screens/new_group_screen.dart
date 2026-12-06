import 'dart:async';

import 'package:flutter/material.dart';
import '../core/palette.dart';
import 'package:flutter/services.dart';

import '../network/network_service.dart';

class NewGroupScreen extends StatefulWidget {
  const NewGroupScreen({super.key});

  @override
  State<NewGroupScreen> createState() => _NewGroupScreenState();
}

class _NewGroupScreenState extends State<NewGroupScreen> {
  final _title = TextEditingController();
  final _search = TextEditingController();
  final Set<int> _selected = <int>{};
  final Map<int, String> _selectedNames = <int, String>{};

  List<Map<String, dynamic>> _results = [];
  bool _searching = false;
  bool _creating = false;
  bool _loadingAccount = true;
  String? _error;
  int? _currentUserId;
  int _searchRequest = 0;

  @override
  void initState() {
    super.initState();
    _loadCurrentUser();
  }

  Future<void> _loadCurrentUser() async {
    try {
      final user = await NetworkService.instance.currentUser();
      final id = int.tryParse('${user['id'] ?? ''}');
      if (!mounted) return;
      setState(() {
        _currentUserId = id;
        _loadingAccount = false;
      });
      // If a search was started before the account loaded, filter it again.
      if (_search.text.trim().length >= 2) {
        await _find(_search.text);
      }
    } catch (_) {
      if (mounted) setState(() => _loadingAccount = false);
    }
  }

  Future<void> _find(String value) async {
    final query = value.trim();
    final request = ++_searchRequest;
    if (query.length < 2) {
      if (mounted) {
        setState(() {
          _results = [];
          _searching = false;
          _error = null;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _searching = true;
        _error = null;
      });
    }

    try {
      final found = await NetworkService.instance.searchUsers(query);
      if (!mounted || request != _searchRequest) return;

      final filtered = found.where((user) {
        final id = int.tryParse('${user['id'] ?? ''}');
        return id != null && id > 0 && id != _currentUserId;
      }).toList();

      setState(() {
        _results = filtered;
        _searching = false;
      });
    } catch (e) {
      if (mounted && request == _searchRequest) {
        setState(() {
          _searching = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  void _toggleUser(int id, bool selected) {
    if (id <= 0 || id == _currentUserId) return;
    HapticFeedback.selectionClick();
    setState(() {
      if (selected) {
        _selected.add(id);
        final match = _results.where(
          (user) => int.tryParse('${user['id'] ?? ''}') == id,
        );
        _selectedNames[id] = match.isEmpty
            ? 'Пользователь $id'
            : '${match.first['username'] ?? 'Пользователь'}';
      } else {
        _selected.remove(id);
        _selectedNames.remove(id);
      }
      _error = null;
    });
  }

  Future<void> _create() async {
    if (_creating) return;

    final title = _title.text.trim();
    if (title.length < 2 || title.length > 48) {
      setState(() =>
          _error = 'Название группы должно содержать от 2 до 48 символов.');
      return;
    }

    // Telegram-style creation: the creator may create a private group alone.
    // The server expects memberIds to contain invited users, not the creator.
    final memberIds = _selected
        .where((id) => id > 0 && id != _currentUserId)
        .toSet()
        .toList();

    if (memberIds.length > 99) {
      setState(
          () => _error = 'В группу можно добавить не более 99 пользователей.');
      return;
    }

    HapticFeedback.mediumImpact();
    setState(() {
      _creating = true;
      _error = null;
    });

    try {
      final conversation =
          await NetworkService.instance.createGroup(title, memberIds);
      if (!mounted) return;
      HapticFeedback.lightImpact();
      Navigator.of(context).pop(conversation);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Новая группа')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _title,
                maxLength: 48,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Название группы',
                  prefixIcon: Icon(Icons.groups_outlined),
                  border: OutlineInputBorder(),
                  counterText: '',
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Участники',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: Text(
                      '${_selected.length}',
                      key: ValueKey(_selected.length),
                      style: TextStyle(
                        color: colors.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Можно создать группу без приглашённых. Ты автоматически станешь её владельцем.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                onChanged: _find,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: 'Найти пользователя',
                  hintText: 'Имя или username',
                  prefixIcon: const Icon(Icons.search),
                  border: const OutlineInputBorder(),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Очистить поиск',
                          onPressed: () {
                            _search.clear();
                            _find('');
                            setState(() {});
                          },
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
              if (_loadingAccount || _searching)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: LinearProgressIndicator(),
                ),
              if (_selected.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _selected.map((id) {
                    final username = _selectedNames[id] ?? 'Пользователь $id';
                    return InputChip(
                      label: Text(username),
                      onDeleted:
                          _creating ? null : () => _toggleUser(id, false),
                    );
                  }).toList(),
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _error!,
                    style: TextStyle(color: colors.error),
                  ),
                ),
              const SizedBox(height: 8),
              Expanded(
                child: _results.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _search.text.trim().length < 2
                                ? 'Введи минимум 2 символа, чтобы найти человека.'
                                : _searching
                                    ? 'Ищем пользователей…'
                                    : 'Никого не найдено. Попробуй другой запрос.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ),
                      )
                    : ListView.separated(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: _results.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 4),
                        itemBuilder: (context, index) {
                          final user = _results[index];
                          final id = int.tryParse('${user['id'] ?? ''}') ?? -1;
                          final username =
                              '${user['username'] ?? 'Пользователь'}';
                          final selected = _selected.contains(id);

                          return Material(
                            color: selected
                                ? colors.primary.withValues(alpha: 0.10)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(14),
                            child: CheckboxListTile(
                              value: selected,
                              onChanged: _creating || id <= 0
                                  ? null
                                  : (value) => _toggleUser(id, value == true),
                              title: Text(username),
                              secondary: CircleAvatar(
                                backgroundColor: Pal.c(0xFF351322),
                                child: Text(
                                  username.isEmpty
                                      ? '?'
                                      : username.substring(0, 1).toUpperCase(),
                                  style: TextStyle(
                                    color: Pal.c(0xFFE7A0B8),
                                  ),
                                ),
                              ),
                              controlAffinity: ListTileControlAffinity.trailing,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 54,
                child: FilledButton.icon(
                  onPressed: _creating ? null : _create,
                  icon: _creating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.group_add),
                  label: Text(
                    _creating ? 'Создаём группу…' : 'Создать группу',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
