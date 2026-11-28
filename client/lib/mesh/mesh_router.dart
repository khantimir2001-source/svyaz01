import '../models/message.dart';
import 'mesh_packet.dart';

class MeshRouter {
  final String deviceId;
  final Set<String> seen = {};

  MeshRouter(this.deviceId);

  bool accept(SvyazMessage message) {
    if (message.ttl <= 0) return false;
    if (seen.contains(message.id)) return false;
    seen.add(message.id);
    return true;
  }

  MeshPacket create(SvyazMessage message) {
    return MeshPacket(
      message: message,
      originDevice: deviceId,
      destinationDevice: message.recipientId,
      path: [deviceId],
    );
  }
}
