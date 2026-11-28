class SvyazConfig {
  static const String appName = 'связЬ';
  static const String version = '1.5.0';
  // Android emulator. For a physical phone, replace with server IP/domain.
  static const String serverUrl = String.fromEnvironment(
    'SVYAZ_SERVER_URL',
    defaultValue: 'http://127.0.0.1:8787',
  );
  static const int maxMessageLength = 4000;
  static const int defaultMeshTtl = 8;
  static const int syncIntervalSeconds = 5;
}
