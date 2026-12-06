import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../network/network_service.dart';
import '../security/identity.dart';

class AuthService {
  AuthService({NetworkService? network})
      : _network = network ?? NetworkService.instance;
  final NetworkService _network;
  static const _storage = FlutterSecureStorage();
  Map<String, dynamic>? currentUser;
  bool get isAuthenticated => _network.token != null && currentUser != null;

  Future<void> login(String username, String password) async {
    currentUser = await _network.login(username, password);
    final token = _network.token;
    if (token != null) await _storage.write(key: 'auth_token', value: token);
    await _publishDeviceIdentity();
  }

  Future<void> register(String username, String password,
      {String? phone}) async {
    currentUser = await _network.register(username, password, phone: phone);
    final token = _network.token;
    if (token != null) await _storage.write(key: 'auth_token', value: token);
    await _publishDeviceIdentity();
  }

  Future<bool> restoreSession() async {
    final token = await _storage.read(key: 'auth_token');
    if (token == null || token.isEmpty) return false;
    _network.token = token;
    try {
      currentUser = await _network.currentUser();
      await _publishDeviceIdentity();
      return true;
    } catch (_) {
      await logout();
      return false;
    }
  }

  Future<void> _publishDeviceIdentity() async {
    final identity = await SvyazIdentity.loadOrCreate();
    await identity.publish(_network);
  }

  Future<void> logout() async {
    await _network.disconnectRealtime();
    _network.token = null;
    currentUser = null;
    await _storage.delete(key: 'auth_token');
  }
}
