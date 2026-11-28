import '../models/message.dart';

class MeshPacket {
  final SvyazMessage message;
  final String originDevice;
  final String destinationDevice;
  final List<String> path;

  const MeshPacket({
    required this.message,
    required this.originDevice,
    required this.destinationDevice,
    required this.path,
  });

  bool get expired =>
      message.ttl <= 0 || message.hopCount >= message.ttl;

  MeshPacket forward(String relayDevice) {
    return MeshPacket(
      message: message.copyWith(
        hopCount: message.hopCount + 1,
        ttl: message.ttl - 1,
        transport: MessageTransport.relay,
      ),
      originDevice: originDevice,
      destinationDevice: destinationDevice,
      path: [...path, relayDevice],
    );
  }
}
