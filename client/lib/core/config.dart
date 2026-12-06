class SvyazConfig {
  static const String appName = 'свяzь';
  static const String version = '1.6.0';
  // Android emulator. For a physical phone, replace with server IP/domain.
  static const String serverUrl = String.fromEnvironment(
    'SVYAZ_SERVER_URL',
    defaultValue: 'http://100.113.139.60:8787',
  );
  static const int maxMessageLength = 4000;
  static const int defaultMeshTtl = 8;
  static const int syncIntervalSeconds = 5;
}
