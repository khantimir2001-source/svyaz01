class UpdateManifest {
  final String version;
  final String url;
  final String sha256;
  final String notes;

  const UpdateManifest({
    required this.version,
    required this.url,
    required this.sha256,
    required this.notes,
  });

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    return UpdateManifest(
      version: json['version'] as String,
      url: json['url'] as String,
      sha256: json['sha256'] as String,
      notes: json['notes'] as String? ?? '',
    );
  }
}
