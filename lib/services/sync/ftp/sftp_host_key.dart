import 'dart:convert';

/// The SSH host key an SFTP profile trusts, recorded on its first connection.
///
/// [host] and [port] say which address presented the key. Identity is the key
/// itself: a later connection is trusted when its [fingerprint] matches,
/// whatever address the profile points at by then.
class SftpHostKey {
  final String host;
  final int port;

  /// Host-key algorithm negotiated for the connection, e.g. `ssh-ed25519` or
  /// `rsa-sha2-512`. Shown to users only: one RSA key can be negotiated under
  /// different algorithm names, so trust compares [fingerprint] alone. Empty
  /// for a key pinned ahead of any connection, which knows only the
  /// fingerprint.
  final String keyType;

  /// OpenSSH-style `SHA256:<base64>` fingerprint, the same text
  /// `ssh-keygen -lf` prints on the server, so users can compare the two.
  final String fingerprint;

  final DateTime recordedAt;

  const SftpHostKey({
    required this.host,
    required this.port,
    required this.keyType,
    required this.fingerprint,
    required this.recordedAt,
  });

  String get endpoint => '$host:$port';

  /// `<type> <fingerprint>`, the form shown to users and written to the log.
  String get display => keyType.isEmpty ? fingerprint : '$keyType $fingerprint';

  /// [text] as the `SHA256:<base64>` fingerprint a connection presents, or
  /// null when it is not one. Trust compares the text exactly, so trailing
  /// `=` padding, which OpenSSH leaves out, is dropped.
  static String? parseFingerprint(String text) {
    const prefix = 'SHA256:';
    final trimmed = text.trim();
    if (!trimmed.startsWith(prefix)) return null;
    final body = trimmed
        .substring(prefix.length)
        .replaceFirst(RegExp(r'=+$'), '');
    final List<int> digest;
    try {
      digest = base64.decode(base64.normalize(body));
    } on FormatException {
      return null;
    }
    if (digest.length != 32) return null;
    final canonical = base64.encode(digest).replaceAll('=', '');
    // Rejects characters the decoder tolerates, such as URL-safe ones.
    return canonical == body ? '$prefix$canonical' : null;
  }

  /// The fingerprint hashes the whole public key blob, key type included.
  bool sameKeyAs(SftpHostKey other) => fingerprint == other.fingerprint;

  Map<String, Object?> toJson() => {
    'host': host,
    'port': port,
    'keyType': keyType,
    'fingerprint': fingerprint,
    'recordedAt': recordedAt.toUtc().toIso8601String(),
  };

  static SftpHostKey fromJson(Map<String, Object?> json) => SftpHostKey(
    host: json['host'] as String,
    port: json['port'] as int,
    keyType: json['keyType'] as String,
    fingerprint: json['fingerprint'] as String,
    recordedAt: DateTime.parse(json['recordedAt'] as String),
  );

  String encode() => jsonEncode(toJson());

  static SftpHostKey decode(String raw) =>
      fromJson(jsonDecode(raw) as Map<String, Object?>);
}
