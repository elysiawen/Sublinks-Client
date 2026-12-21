import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/common/preferences.dart';

/// The SubLinks server this build talks to, overridable at build time.
const subLinksApiUrl = String.fromEnvironment(
  'SUBLINKS_API_URL',
  defaultValue: 'http://192.168.50.87:3001',
);

const _apiTimeout = Duration(seconds: 20);

final class SubLinksException implements Exception {
  final String message;
  final int? statusCode;

  const SubLinksException(this.message, {this.statusCode});

  bool get isUnauthorized =>
      statusCode == HttpStatus.unauthorized ||
      statusCode == HttpStatus.forbidden;

  @override
  String toString() => message;
}

final class SubLinksSession {
  final String token;
  final String? refreshToken;
  final Map<String, Object?>? user;

  const SubLinksSession({required this.token, this.refreshToken, this.user});
}

final class SubLinksLoginResult {
  final SubLinksSession? session;
  final bool requires2FA;
  final String? message;

  const SubLinksLoginResult({
    this.session,
    this.requires2FA = false,
    this.message,
  });
}

final class SubLinksDeviceAuthorization {
  final String deviceCode;
  final String verificationUri;
  final Duration interval;
  final Duration expiresIn;

  const SubLinksDeviceAuthorization({
    required this.deviceCode,
    required this.verificationUri,
    required this.interval,
    required this.expiresIn,
  });
}

enum SubLinksDeviceStatus { approved, pending, denied, expired }

final class SubLinksDevicePoll {
  final SubLinksDeviceStatus status;
  final SubLinksSession? session;

  const SubLinksDevicePoll(this.status, {this.session});
}

final class SubLinksQrScanInfo {
  final String ip;
  final String ua;

  const SubLinksQrScanInfo({required this.ip, required this.ua});
}

final class SubLinksSubscription {
  final String name;
  final String url;

  const SubLinksSubscription({required this.name, required this.url});

  factory SubLinksSubscription.fromJson(Map<String, Object?> json) {
    return SubLinksSubscription(
      name: (json['name'] ?? json['label'] ?? '').toString().trim(),
      url: (json['url'] ?? json['link'] ?? '').toString().trim(),
    );
  }
}

/// The account card reads whatever the server sends, field names included.
class SubLinksUser {
  final Map<String, Object?> raw;

  const SubLinksUser(this.raw);

  String get nickname {
    for (final key in ['nickname', 'name', 'displayName', 'username']) {
      final value = raw[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return '';
  }

  String get avatar {
    for (final key in ['avatar', 'avatarUrl', 'avatar_url']) {
      final value = raw[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return '';
  }

  String get level {
    for (final key in ['level', 'group', 'plan', 'planName', 'role']) {
      final value = raw[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
      if (value is num) {
        return value.toInt().toString();
      }
    }
    return '';
  }

  /// Bytes left, when the server reports them.
  int? get trafficLeft {
    for (final key in [
      'trafficLeft',
      'traffic_left',
      'remainingTraffic',
      'transfer_enable',
    ]) {
      final value = raw[key];
      if (value is num) {
        return value.toInt();
      }
      if (value is String) {
        final parsed = int.tryParse(value);
        if (parsed != null) {
          return parsed;
        }
      }
    }
    return null;
  }

  /// The expiry the server reports, if it reports one.
  DateTime? get expiredAt {
    for (final key in ['expiredAt', 'expireAt', 'expireTime', 'expired_at']) {
      final value = raw[key];
      if (value is String && value.isNotEmpty) {
        final parsed = DateTime.tryParse(value);
        if (parsed != null) {
          return parsed;
        }
        final seconds = int.tryParse(value);
        if (seconds != null) {
          return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
        }
      }
      if (value is num) {
        final number = value.toInt();
        return DateTime.fromMillisecondsSinceEpoch(
          number > 100000000000 ? number : number * 1000,
        );
      }
    }
    return null;
  }
}

/// Talks to the SubLinks server; every call throws [SubLinksException].
class SubLinksApi {
  SubLinksApi({required this.baseUrl, required this.userAgent, Dio? dio})
    : _dio = dio ?? _defaultDio();

  final String baseUrl;
  final String userAgent;
  final Dio _dio;

  /// The service is the user's own, often on the local network, so it is
  /// reached without the Core's proxy in between.
  factory SubLinksApi.direct({
    required String baseUrl,
    required String userAgent,
  }) {
    final dio = _defaultDio();
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => HttpClient()
        ..connectionTimeout = _apiTimeout
        ..findProxy = ((_) => 'DIRECT'),
    );
    return SubLinksApi(baseUrl: baseUrl, userAgent: userAgent, dio: dio);
  }

  static Dio _defaultDio() {
    return Dio(
      BaseOptions(
        connectTimeout: _apiTimeout,
        receiveTimeout: _apiTimeout,
        sendTimeout: _apiTimeout,
        headers: {'Content-Type': 'application/json'},
      ),
    );
  }

  Uri _uri(String path) {
    final root = baseUrl.trim().endsWith('/')
        ? baseUrl.trim().substring(0, baseUrl.trim().length - 1)
        : baseUrl.trim();
    return Uri.parse('$root$path');
  }

  Map<String, String> _headers([String? token]) {
    return {
      'User-Agent': userAgent,
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  Future<({int status, Object? data})> _send(
    String method,
    String path, {
    Object? body,
    String? token,
  }) async {
    try {
      final response = await _dio.request<dynamic>(
        _uri(path).toString(),
        data: body,
        options: Options(
          method: method,
          headers: _headers(token),
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
      return (status: response.statusCode ?? 0, data: response.data);
    } on DioException catch (error) {
      throw SubLinksException(
        error.message ?? error.type.name,
        statusCode: error.response?.statusCode,
      );
    }
  }

  static Map<String, Object?> _asMap(Object? data) {
    if (data is Map<String, Object?>) return data;
    if (data is Map) return data.cast<String, Object?>();
    if (data is String && data.isNotEmpty) {
      final decoded = _tryDecode(data);
      if (decoded is Map) return decoded.cast<String, Object?>();
    }
    return const {};
  }

  static Object? _tryDecode(String data) {
    try {
      return const JsonDecoder().convert(data);
    } on FormatException {
      return null;
    }
  }

  String _messageOf(Map<String, Object?> data, int status) {
    for (final key in ['message', 'error']) {
      final value = data[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return 'HTTP $status';
  }

  Map<String, Object?>? _userOf(Map<String, Object?> data) {
    final user = data['user'];
    if (user is Map) return user.cast<String, Object?>();
    if (data.containsKey('username') || data.containsKey('nickname')) {
      return data;
    }
    return null;
  }

  String? _tokenOf(Map<String, Object?> data) {
    for (final key in ['token', 'accessToken', 'access_token']) {
      final value = data[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return null;
  }

  String? _refreshTokenOf(Map<String, Object?> data) {
    final value = data['refreshToken'] ?? data['refresh_token'];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  Future<SubLinksLoginResult> login({
    required String username,
    required String password,
    required String deviceInfo,
    required String clientId,
    String? twoFactorCode,
  }) async {
    final result = await _send(
      'POST',
      '/api/client/auth/login',
      body: {
        'username': username,
        'password': password,
        'deviceInfo': deviceInfo,
        'clientId': clientId,
        if (twoFactorCode != null && twoFactorCode.isNotEmpty)
          'code': twoFactorCode,
      },
    );
    final data = _asMap(result.data);
    if (result.status != HttpStatus.ok) {
      throw SubLinksException(
        _messageOf(data, result.status),
        statusCode: result.status,
      );
    }
    if (data['requires2FA'] == true) {
      return SubLinksLoginResult(
        requires2FA: true,
        message: _messageOf(data, result.status),
      );
    }
    final token = _tokenOf(data);
    if (token == null) {
      throw const SubLinksException('The server sent no token');
    }
    return SubLinksLoginResult(
      session: SubLinksSession(
        token: token,
        refreshToken: _refreshTokenOf(data),
        user: _userOf(data),
      ),
    );
  }

  Future<SubLinksDeviceAuthorization> authorizeDevice({
    required String deviceInfo,
    required String clientId,
  }) async {
    final result = await _send(
      'POST',
      '/api/client/auth/device/authorize',
      body: {'deviceInfo': deviceInfo, 'clientId': clientId},
    );
    final data = _asMap(result.data);
    final deviceCode = data['deviceCode'];
    final verificationUri = data['verificationUri'] ?? data['verification_uri'];
    if (result.status != HttpStatus.ok ||
        deviceCode is! String ||
        verificationUri is! String) {
      throw SubLinksException(
        _messageOf(data, result.status),
        statusCode: result.status,
      );
    }
    final interval = data['interval'];
    final expiresIn = data['expiresIn'];
    return SubLinksDeviceAuthorization(
      deviceCode: deviceCode,
      verificationUri: verificationUri,
      interval: Duration(
        seconds: interval is num && interval > 0 ? interval.toInt() : 5,
      ),
      expiresIn: Duration(
        seconds: expiresIn is num && expiresIn > 0 ? expiresIn.toInt() : 300,
      ),
    );
  }

  Future<SubLinksDevicePoll> pollDevice(String deviceCode) async {
    final result = await _send(
      'POST',
      '/api/client/auth/device/token',
      body: {'deviceCode': deviceCode},
    );
    final data = _asMap(result.data);
    if (result.status == HttpStatus.ok && data['success'] == true) {
      final token = _tokenOf(data);
      if (token == null) {
        throw const SubLinksException('The server sent no token');
      }
      return SubLinksDevicePoll(
        SubLinksDeviceStatus.approved,
        session: SubLinksSession(
          token: token,
          refreshToken: _refreshTokenOf(data),
          user: _userOf(data),
        ),
      );
    }
    final error = (data['error'] ?? '').toString();
    if (error.contains('pending')) {
      return const SubLinksDevicePoll(SubLinksDeviceStatus.pending);
    }
    if (error.contains('denied')) {
      return const SubLinksDevicePoll(SubLinksDeviceStatus.denied);
    }
    if (error.contains('expired') || result.status == HttpStatus.gone) {
      return const SubLinksDevicePoll(SubLinksDeviceStatus.expired);
    }
    throw SubLinksException(
      _messageOf(data, result.status),
      statusCode: result.status,
    );
  }

  /// A null result means the refresh token is no longer good. Network or
  /// server failures throw so a temporary outage keeps the saved session.
  Future<String?> refresh(String refreshToken) async {
    final result = await _send(
      'POST',
      '/api/client/auth/refresh',
      body: {'refreshToken': refreshToken},
    );
    if (result.status == HttpStatus.badRequest ||
        result.status == HttpStatus.unauthorized ||
        result.status == HttpStatus.forbidden) {
      return null;
    }
    if (result.status < 200 || result.status >= 300) {
      throw SubLinksException(
        _messageOf(_asMap(result.data), result.status),
        statusCode: result.status,
      );
    }
    return _tokenOf(_asMap(result.data));
  }

  Future<Map<String, Object?>?> fetchUser(String token) async {
    final result = await _send('GET', '/api/client/auth/user', token: token);
    final data = _asMap(result.data);
    if (result.status == HttpStatus.unauthorized) {
      throw SubLinksException(
        _messageOf(data, result.status),
        statusCode: result.status,
      );
    }
    if (result.status != HttpStatus.ok) {
      throw SubLinksException(
        _messageOf(data, result.status),
        statusCode: result.status,
      );
    }
    return _userOf(data);
  }

  Future<List<SubLinksSubscription>> fetchSubscriptions(String token) async {
    final result = await _send(
      'GET',
      '/api/client/subscriptions',
      token: token,
    );
    final data = _asMap(result.data);
    if (result.status != HttpStatus.ok) {
      throw SubLinksException(
        _messageOf(data, result.status),
        statusCode: result.status,
      );
    }
    final list = data['subscriptions'];
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (item is Map)
          SubLinksSubscription.fromJson(item.cast<String, Object?>()),
    ].where((item) => item.url.isNotEmpty).toList();
  }

  Future<SubLinksQrScanInfo> scanQrLogin(String token) async {
    final result = await _send(
      'POST',
      '/api/client/auth/qr/scan',
      body: {'token': token},
    );
    final data = _asMap(result.data);
    if (result.status != HttpStatus.ok || data['success'] != true) {
      throw SubLinksException(
        _messageOf(data, result.status),
        statusCode: result.status,
      );
    }
    final info = _asMap(data['data']);
    return SubLinksQrScanInfo(
      ip: (info['ip'] ?? '').toString().trim(),
      ua: (info['ua'] ?? '').toString().trim(),
    );
  }

  Future<String?> confirmQrLogin(String token, String qrToken) async {
    final result = await _send(
      'POST',
      '/api/client/auth/qr/confirm',
      body: {'token': qrToken},
      token: token,
    );
    final data = _asMap(result.data);
    if (result.status != HttpStatus.ok || data['success'] == false) {
      throw SubLinksException(
        _messageOf(data, result.status),
        statusCode: result.status,
      );
    }
    final message = data['message'];
    return message is String && message.trim().isNotEmpty
        ? message.trim()
        : null;
  }

  Future<void> rejectQrLogin(String token, String qrToken) async {
    final result = await _send(
      'POST',
      '/api/client/auth/qr/reject',
      body: {'token': qrToken},
      token: token,
    );
    final data = _asMap(result.data);
    if (result.status != HttpStatus.ok || data['success'] == false) {
      throw SubLinksException(
        _messageOf(data, result.status),
        statusCode: result.status,
      );
    }
  }

  Future<void> logout(String? refreshToken) async {
    if (refreshToken == null || refreshToken.isEmpty) return;
    try {
      await _send(
        'POST',
        '/api/client/auth/logout',
        body: {'refreshToken': refreshToken},
      );
    } on SubLinksException {
      // A local logout still counts when the server cannot be reached.
    }
  }
}

/// What the server knows this install as.
class SubLinksDevice {
  SubLinksDevice(this.clientId);

  final String clientId;

  static String get hostname {
    try {
      final name = Platform.localHostname.trim();
      if (name.isNotEmpty) return name;
    } on SocketException {
      return 'unknown';
    }
    return 'unknown';
  }

  /// Stable per device, like the desktop client's hostname hash.
  static Future<SubLinksDevice> load(String deviceInfo) async {
    final cached = await preferences.getSubLinksClientId();
    if (cached != null && cached.isNotEmpty) {
      return SubLinksDevice(cached);
    }
    final clientId = 'sl-${_hash(deviceInfo)}';
    await preferences.saveSubLinksClientId(clientId);
    return SubLinksDevice(clientId);
  }

  static String _hash(String value) {
    var hash = 5381;
    for (final unit in value.codeUnits) {
      hash = ((hash << 5) + hash + unit) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }
}
