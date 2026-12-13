import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Pairing credentials issued by POST /auth/pair/confirm.
class Code27Credentials {
  const Code27Credentials({
    required this.userId,
    required this.localSecret,
    this.sessionId = '',
    this.deviceId = '',
    this.deviceName = '',
    this.authScope = 'permanent',
  });

  final String userId;

  /// Raw HMAC secret string; used as UTF-8 bytes, never hex/base64-decoded.
  final String localSecret;

  /// Sent as X-Local-Session-Id whenever nonempty.
  final String sessionId;
  final String deviceId;
  final String deviceName;
  final String authScope;

  /// CODE27 grants either a permanent pairing or a 12-hour "session" one
  /// that also ends when its service restarts.
  bool get isPermanent => authScope != 'session';

  /// Friendly name. CODE27 reports e.g. "Codie-<64 hex chars>-192.168.1.242",
  /// shown here as "Codie (192.168.1.242)".
  String get displayName {
    final m = RegExp(r'^(.*?)-[0-9a-fA-F]{16,}-(.+)$').firstMatch(deviceName);
    if (m != null) return '${m[1]} (${m[2]})';
    return deviceName.isEmpty ? 'CODE27' : deviceName;
  }

  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'local_secret': localSecret,
        'local_session_id': sessionId,
        'device_id': deviceId,
        'name': deviceName,
        'auth_scope': authScope,
      };

  factory Code27Credentials.fromJson(Map<String, dynamic> j) => Code27Credentials(
        userId: j['user_id'] as String? ?? '',
        localSecret: j['local_secret'] as String? ?? '',
        sessionId: j['local_session_id'] as String? ?? '',
        deviceId: j['device_id'] as String? ?? '',
        deviceName: j['name']?.toString() ?? '',
        authScope: j['auth_scope'] as String? ?? 'permanent',
      );
}

/// Keeps credentials in Android Keystore-backed secure storage.
class Code27CredentialStore {
  Code27CredentialStore(this._secure);
  final FlutterSecureStorage _secure;
  static const _key = 'code27_credentials';

  Future<Code27Credentials?> load() async {
    final raw = await _secure.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final c = Code27Credentials.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      return c.localSecret.isEmpty || c.userId.isEmpty ? null : c;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(Code27Credentials c) => _secure.write(key: _key, value: jsonEncode(c.toJson()));
  Future<void> clear() => _secure.delete(key: _key);
}

final code27CredentialStoreProvider =
    Provider<Code27CredentialStore>((ref) => Code27CredentialStore(const FlutterSecureStorage()));

/// Loaded before runApp and overridden in main().
final initialCredentialsProvider = Provider<Code27Credentials?>((ref) => null);

class CredentialsNotifier extends Notifier<Code27Credentials?> {
  @override
  Code27Credentials? build() => ref.watch(initialCredentialsProvider);

  Future<void> set(Code27Credentials c) async {
    await ref.read(code27CredentialStoreProvider).save(c);
    state = c;
  }

  Future<void> clear() async {
    await ref.read(code27CredentialStoreProvider).clear();
    state = null;
  }
}

final code27CredentialsProvider =
    NotifierProvider<CredentialsNotifier, Code27Credentials?>(CredentialsNotifier.new);
