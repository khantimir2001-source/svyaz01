import 'package:flutter/material.dart';
import '../terminal/terminal.dart';

class TerminalScreen extends StatefulWidget {
  const TerminalScreen({super.key});
  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class _TerminalScreenState extends State<TerminalScreen> {
  final _input = TextEditingController();
  final _terminal = SvyazTerminal();
  final List<String> _lines = ['свяzь terminal ready. Введите help.'];
  bool _busy = false;
  Future<void> _run() async {
    final command = _input.text.trim();
    if (command.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _lines.add('> $command');
      _busy = true;
    });
    final result = await _terminal.execute(command);
    if (mounted)
      setState(() {
        _lines.addAll(result.split('\n'));
        _busy = false;
      });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Terminal')),
      body: Column(children: [
        Expanded(
            child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _lines.length,
                itemBuilder: (_, i) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(_lines[i],
                        style: const TextStyle(fontFamily: 'monospace'))))),
        SafeArea(
            top: false,
            child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(children: [
                  Expanded(
                      child: TextField(
                          controller: _input,
                          enabled: !_busy,
                          onSubmitted: (_) => _run(),
                          decoration: const InputDecoration(
                              prefixText: '> ', hintText: 'Команда'))),
                  IconButton(
                      onPressed: _busy ? null : _run,
                      icon: const Icon(Icons.play_arrow))
                ]))),
      ]));
}
