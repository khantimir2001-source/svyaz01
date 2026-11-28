import '../models/message.dart';

abstract interface class MessageTransport {
  Future<bool> send(SvyazMessage message);
  Future<bool> available();
}

class InternetTransport implements MessageTransport {
  final Future<bool> Function(SvyazMessage) sender;
  final Future<bool> Function() health;

  InternetTransport({required this.sender, required this.health});

  @override
  Future<bool> available() => health();

  @override
  Future<bool> send(SvyazMessage message) => sender(message);
}

class P2PTransport implements MessageTransport {
  final Future<bool> Function() availability;
  final Future<bool> Function(SvyazMessage) sender;

  P2PTransport({
    required this.availability,
    required this.sender,
  });

  @override
  Future<bool> available() => availability();

  @override
  Future<bool> send(SvyazMessage message) => sender(message);
}
