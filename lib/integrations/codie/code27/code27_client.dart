import 'dart:convert';
import 'dart:typed_data';

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../codie_api.dart';
import 'code27_bridge_link.dart';
import 'code27_credentials.dart';
import 'code27_signer.dart';
import 'code27_turn_audio.dart' show WsConnector;

/// All CODE27 endpoints are served under this prefix on the device.
const code27ApiPrefix = '/v1/api';

/// Error codes / HTTP statuses from the CODE27 API, mapped to readable text.
class Code27Exception extends CodieApiException {
  Code27Exception(this.code, String message, {this.status, super.cause}) : super(message);
  final String? code;
  final int? status;

  bool get isAuthError => const {
        'UNAUTHORIZED',
        'INVALID_SIGNATURE',
        'LOCAL_SECRET_MISMATCH',
        'LOCAL_SECRET_NOT_INITIALIZED',
        'LOCAL_USER_MISMATCH',
        'LOCAL_SESSION_EXPIRED',
      }.contains(code);
}

/// Thin signed HTTP client for the CODE27 Local Network API.
///
/// Handles base path, JSON envelope `{success, data, code, message}`,
/// LocalHMAC signing and error mapping. Endpoint-specific logic lives in
/// [Code27CodieApi].
///
/// Two ways to reach CODE27:
/// - direct: [baseUrl] is the device itself (LAN or Tailscale address);
/// - through a Codie Bridge PC ([bridge]): requests go to the bridge over
///   pinned TLS with the bridge token, and the bridge passes them to CODE27
///   unchanged. The LocalHMAC signature doesn't cover the host, so signing
///   is the same either way.
class Code27Client {
  Code27Client({String baseUrl = '', Code27Credentials? credentials, Dio? dio, this.bridge})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 6),
              sendTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30),
            )) {
    final link = bridge;
    // Through a bridge, the real base URL is set per request once the bridge
    // is found; Dio needs a valid one before that.
    _dio.options.baseUrl = link != null ? 'https://bridge.invalid$code27ApiPrefix' : '$baseUrl$code27ApiPrefix';
    _origin = Uri.parse(baseUrl);
    if (link != null) {
      _dio.httpClientAdapter = IOHttpClientAdapter(createHttpClient: link.httpClient);
      // Must run before signing: it sets the base URL the signer reads.
      _dio.interceptors.add(_BridgeInterceptor(link, _dio));
    }
    if (credentials != null) {
      _signer = Code27Signer(credentials);
      _dio.interceptors.add(_SigningInterceptor(_signer!));
    }
  }

  final Dio _dio;
  late final Uri _origin;
  Code27Signer? _signer;

  /// Set when CODE27 is reached through a Codie Bridge PC.
  final Code27BridgeLink? bridge;

  /// WebSocket URL for a device path such as /v1/ws/chat/turns/{id}/audio.
  Future<Uri> wsUri(String path) async {
    final link = bridge;
    Uri origin = _origin;
    if (link != null) {
      try {
        origin = (await link.endpoint()).baseUri;
      } on BridgeUnreachable catch (e) {
        throw Code27Exception('BRIDGE_UNREACHABLE', e.message, cause: e);
      }
    }
    return origin.replace(scheme: origin.scheme == 'https' ? 'wss' : 'ws', path: path, query: null);
  }

  /// How to open WebSockets: through the bridge (pinned, with its token) or
  /// null for a plain connection.
  WsConnector? get wsConnector => bridge?.connectWebSocket;

  /// LocalHMAC values for a signed GET with an empty body (WebSocket upgrade).
  Map<String, String> signedGet(String path) {
    final signer = _signer;
    if (signer == null) throw Code27Exception('UNAUTHORIZED', 'Not paired with CODE27.');
    return signer.headersFor(method: 'GET', path: path, payloadMode: PayloadMode.empty, body: const []);
  }

  Uri get baseUri => Uri.parse(_dio.options.baseUrl);

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send(() => _dio.get<dynamic>(path, queryParameters: query));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(() => _dio.post<dynamic>(path, data: body));

  Future<dynamic> put(String path, Object? body) => _send(() => _dio.put<dynamic>(path, data: body));

  Future<Uint8List?> getBytes(String path, {Map<String, dynamic>? query}) async {
    try {
      final res = await _dio.get<List<int>>(
        path,
        queryParameters: query,
        options: Options(responseType: ResponseType.bytes),
      );
      final data = res.data;
      return data == null ? null : Uint8List.fromList(data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      throw _map(e);
    }
  }

  /// Unwraps the `{success, data}` envelope and returns `data`.
  Future<dynamic> _send(Future<Response<dynamic>> Function() call) async {
    try {
      final res = await call();
      final body = res.data;
      if (body is Map<String, dynamic>) {
        if (body['success'] == false) {
          throw Code27Exception(
            body['code'] as String?,
            _friendly(body['code'] as String?, body['message'] as String?),
            status: res.statusCode,
          );
        }
        return body.containsKey('data') ? body['data'] : body;
      }
      return body;
    } on DioException catch (e) {
      throw _map(e);
    }
  }

  Code27Exception _map(DioException e) {
    final status = e.response?.statusCode;
    final body = e.response?.data;
    String? code;
    String? message;
    if (body is Map) {
      code = body['code'] as String?;
      message = (body['message'] ?? body['error'])?.toString();
    }
    final cause = e.error;
    if (cause is BridgeUnreachable) return Code27Exception('BRIDGE_UNREACHABLE', cause.message, cause: e);
    if (status == null) {
      return Code27Exception(
        null,
        bridge != null
            ? "Can't reach the bridge. Check that the bridge PC is on and Codie Bridge is running."
            : "Can't reach CODE27. Check the address, and that your VPN is connected if you use one.",
        cause: e,
      );
    }
    if (bridge != null && status == 401 && code == null) {
      // The bridge itself refused (wrong token), not CODE27.
      return Code27Exception('BRIDGE_UNAUTHORIZED', 'The bridge rejected this phone. Scan its setup code again.',
          status: status, cause: e);
    }
    return Code27Exception(code, _friendly(code, message ?? 'HTTP $status'), status: status, cause: e);
  }

  static String _friendly(String? code, String? fallback) => switch (code) {
        'INVALID_SIGNATURE' || 'LOCAL_SECRET_MISMATCH' || 'LOCAL_USER_MISMATCH' || 'UNAUTHORIZED' =>
          'CODE27 rejected this app\'s credentials. Pair again in Settings.',
        'LOCAL_SESSION_EXPIRED' => 'The pairing session expired. Pair again in Settings.',
        'REQUEST_EXPIRED' => "The phone's clock is too far from CODE27's clock (over 5 minutes).",
        'PAYLOAD_MODE_MISMATCH' => 'Request signing mismatch (payload mode). Please report this.',
        'DEVICE_BLOCKED' => 'CODE27 is locked or its screen is off.',
        'DEVICE_BUSY' => 'Codie is busy right now.',
        'AMBIENT_MODE_BLOCKED' => 'CODE27 is in a mode that blocks conversation (e.g. music).',
        'SERVICE_NOT_READY' => 'CODE27 is still starting up.',
        'TOKEN_QUOTA_EXCEEDED' => "Codie's AI quota has been used up.",
        'DEVICE_NOT_LOGGED_IN' => 'CODE27 is not logged in to an account.',
        'INVALID_CODE' => 'That pairing code is wrong.',
        'PAIRING_CODE_EXPIRED' => 'The pairing code expired. Request a new one.',
        'PAIRING_REQUEST_RATE_LIMITED' => 'Too many pairing attempts. Wait a minute and try again.',
        'CAPABILITY_REQUIRED' => 'This feature is not enabled on your CODE27.',
        'BRIDGE_DEVICE_UNREACHABLE' => "The bridge PC is running but can't reach CODE27 on your home network.",
        _ => fallback ?? 'CODE27 error${code == null ? '' : ' ($code)'}',
      };

  void close() => _dio.close();
}

/// Points every request at the bridge's current endpoint and adds its
/// token. When the connection fails (bridge moved, or the phone switched
/// between Wi-Fi and mobile data), finds the bridge again and retries once.
/// Only connection failures are retried: those requests never reached the
/// bridge, so a write can't be applied twice.
class _BridgeInterceptor extends Interceptor {
  _BridgeInterceptor(this._link, this._dio);
  final Code27BridgeLink _link;
  final Dio _dio;

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    try {
      final ep = await _link.endpoint();
      options.baseUrl = '${ep.baseUri}$code27ApiPrefix';
      options.headers.addAll(_link.headers);
      handler.next(options);
    } catch (e) {
      handler.reject(DioException(requestOptions: options, error: e, type: DioExceptionType.connectionError), true);
    }
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final o = err.requestOptions;
    final connectFailed = err.type == DioExceptionType.connectionError ||
        err.type == DioExceptionType.connectionTimeout ||
        (err.type == DioExceptionType.unknown && err.error is SocketException);
    if (!connectFailed || err.error is BridgeUnreachable || o.extra['bridgeRetried'] == true) {
      handler.next(err);
      return;
    }
    _link.invalidate();
    o.extra['bridgeRetried'] = true;
    try {
      handler.resolve(await _dio.fetch<dynamic>(o));
    } on DioException catch (e) {
      handler.next(e);
    }
  }
}

/// Serializes the JSON body itself so the exact bytes that are hashed are the
/// bytes that are sent, then adds the LocalHMAC headers.
class _SigningInterceptor extends Interceptor {
  _SigningInterceptor(this._signer);
  final Code27Signer _signer;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    List<int> bytes = const [];
    var mode = PayloadMode.empty;
    final data = options.data;
    if (data != null) {
      final json = data is String ? data : jsonEncode(data);
      options.data = json;
      options.contentType = Headers.jsonContentType;
      bytes = utf8.encode(json);
      mode = PayloadMode.json;
    }
    options.headers.addAll(_signer.headersFor(
      method: options.method,
      path: options.uri.path,
      payloadMode: mode,
      body: bytes,
    ));
    handler.next(options);
  }
}
