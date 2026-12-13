import 'code27_client.dart';
import 'code27_credentials.dart';

class PairingChallenge {
  const PairingChallenge({required this.challengeId, required this.expiresAt, required this.userId});
  final String challengeId;
  final DateTime? expiresAt;
  final String userId;
}

/// Pairing flow: bootstrap → request (CODIE shows a 6-digit code) → confirm.
class Code27Pairing {
  /// [client] must be unsigned (no credentials yet): direct or via a bridge.
  Code27Pairing(this._client);
  final Code27Client _client;

  Future<PairingChallenge> request() async {
    final boot = await _client.get('/auth/bootstrap') as Map<String, dynamic>? ?? const {};
    if (boot['device_logged_in'] == false) {
      throw Code27Exception('DEVICE_NOT_LOGGED_IN', 'CODE27 is not logged in to an account.');
    }
    final data = await _client.post('/auth/pair/request') as Map<String, dynamic>? ?? const {};
    final ms = (data['expires_at_ms'] as num?)?.toInt() ?? 0;
    return PairingChallenge(
      challengeId: data['challenge_id'] as String,
      expiresAt: ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null,
      userId: boot['user_id'] as String? ?? '',
    );
  }

  Future<Code27Credentials> confirm(PairingChallenge challenge, String code) async {
    final data = await _client.post('/auth/pair/confirm', {
      'challenge_id': challenge.challengeId,
      'pairing_code': code.trim(),
      'auth_scope': 'permanent',
    }) as Map<String, dynamic>;
    return Code27Credentials(
      // confirm doesn't echo user_id; it is the bootstrap user.
      userId: (data['user_id'] as String?) ?? challenge.userId,
      localSecret: data['local_secret'] as String,
      sessionId: data['local_session_id'] as String? ?? '',
      deviceId: data['device_id'] as String? ?? '',
      deviceName: data['name']?.toString() ?? '',
      authScope: data['auth_scope'] as String? ?? 'permanent',
    );
  }

  Future<void> cancel(PairingChallenge challenge) async {
    try {
      await _client.post('/auth/pair/cancel', {'challenge_id': challenge.challengeId});
    } catch (_) {}
  }

  void close() => _client.close();
}
