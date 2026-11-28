import '../models/message.dart' show SvyazMessage;
import 'transport.dart';

class MessageRouter {
  final List<MessageTransport> transports;

  MessageRouter(this.transports);

  Future<MessageTransport?> route(SvyazMessage message) async {
    for (final transport in transports) {
      if (await transport.available()) {
        final ok = await transport.send(message);
        if (ok) return transport;
      }
    }
    return null;
  }
}
