import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ChangeNotifier, visibleForTesting;
import 'package:http/http.dart' as http;

import 'session_store.dart' as session;

part 'document_api.dart';
part 'text_tools_api.dart';
part 'expansion_api.dart';

class AuthException implements Exception {
  const AuthException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

class AuthUser {
  const AuthUser({
    required this.id,
    required this.username,
    required this.email,
    required this.role,
  });
  final int id;
  final String username;
  final String email;
  final String role;

  factory AuthUser.fromJson(Map<String, dynamic> json) {
    return AuthUser(
      id: json['id'] as int,
      username: json['username'] as String,
      email: json['email'] as String,
      role: json['role'] as String,
    );
  }
}

class OtpChallenge {
  const OtpChallenge._(
    this.id,
    this.purpose,
    this.expiresAt,
    this.resendAt,
    this.message,
    this._generation,
  );
  final int id;
  final String purpose;
  final DateTime expiresAt;
  final DateTime resendAt;
  final String message;
  final int _generation;

  factory OtpChallenge._parse(
    Map<String, dynamic> data,
    int generation,
    DateTime received,
  ) {
    final id = data['challenge_id'];
    final expiry = data['expires_in'];
    final wait = data['resend_available_in'];
    final purpose = data['purpose'];
    final message = data['message'];
    if (data['verification_required'] != true ||
        id is! int ||
        id <= 0 ||
        expiry is! int ||
        expiry < 0 ||
        wait is! int ||
        wait < 0 ||
        purpose is! String ||
        !const {'registration', 'dormant_login'}.contains(purpose) ||
        message is! String) {
      throw const AuthException(
        'The server returned an invalid verification challenge.',
      );
    }
    return OtpChallenge._(
      id,
      purpose,
      received.add(Duration(seconds: expiry)),
      received.add(Duration(seconds: wait)),
      message,
      generation,
    );
  }
}

class AuthService extends ChangeNotifier {
  AuthService._() : _client = http.Client();

  @visibleForTesting
  AuthService.forTesting({required http.Client client}) : _client = client;
  static final instance = AuthService._();
  static const baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://127.0.0.1:8000',
  );
  final http.Client _client;
  AuthUser? _user;
  String? _token;
  Timer? _expiryTimer;
  DateTime? _expiresAt;
  int _sessionGeneration = 0;
  bool _initialized = false;
  bool _restoring = false;
  String? _restoreError;

  bool get initialized => _initialized;
  bool get restoring => _restoring;
  String? get restoreError => _restoreError;
  String get _storageKey => 'bisayaON.session.v1:$baseUrl';

  void _removeSavedSession() {
    try {
      session.removeSession(_storageKey);
    } catch (_) {
      // Storage may be disabled. Always clear the in-memory session too.
    }
  }

  void _saveSession(String token, DateTime expiresAt) {
    try {
      session.writeSession(
        _storageKey,
        jsonEncode({
          'token': token,
          'expires_at': expiresAt.toUtc().toIso8601String(),
        }),
      );
    } catch (_) {
      throw const AuthException(
        'Browser session storage is blocked. Allow site storage and try logging in again.',
      );
    }
  }

  // Called once at startup, or explicitly by the retry button.
  // A saved token is never enough to open the dashboard: /me must accept it.
  Future<void> restoreSession() async {
    if (_restoring || isSignedIn) return;
    final generation = ++_sessionGeneration;
    _restoring = true;
    _initialized = false;
    _restoreError = null;
    notifyListeners();
    try {
      String? saved;
      try {
        saved = session.readSession(_storageKey);
      } catch (_) {
        // With no accessible session, leave registration/login available.
        return;
      }
      if (saved == null) return;
      String token;
      DateTime expiresAt;
      try {
        final decoded = jsonDecode(saved);
        if (decoded is! Map<String, dynamic> ||
            decoded['token'] is! String ||
            (decoded['token'] as String).isEmpty ||
            decoded['expires_at'] is! String) {
          throw const FormatException('Invalid saved session');
        }
        token = decoded['token'] as String;
        expiresAt = DateTime.parse(decoded['expires_at'] as String);
      } on FormatException {
        _removeSavedSession();
        return;
      }
      if (!DateTime.now().isBefore(expiresAt)) {
        _removeSavedSession();
        return;
      }
      final profile = await _request('/api/auth/me', token: token);
      final user = AuthUser.fromJson(profile);
      if (generation != _sessionGeneration) return;
      final remaining = expiresAt.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        _removeSavedSession();
        return;
      }
      _token = token;
      _user = user;
      _expiresAt = expiresAt;
      _expiryTimer?.cancel();
      _expiryTimer = Timer(remaining, logout);
    } on AuthException catch (error) {
      if (generation != _sessionGeneration) return;
      if (error.statusCode == 401 || error.statusCode == 403) {
        _removeSavedSession();
      } else {
        // A temporary backend/network failure must not delete a valid session.
        _restoreError = error.message;
      }
    } catch (_) {
      if (generation == _sessionGeneration) {
        _restoreError = 'Could not verify your session. Please try again.';
      }
    } finally {
      if (generation == _sessionGeneration) {
        _restoring = false;
        _initialized = true;
        notifyListeners();
      }
    }
  }

  bool get isSignedIn =>
      _user != null &&
      _token != null &&
      _expiresAt != null &&
      DateTime.now().isBefore(_expiresAt!);
  AuthUser? get user => isSignedIn ? _user : null;

  void expireIfNeeded() {
    if (_token != null && !isSignedIn) logout();
  }

  Uri _url(String path) =>
      Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}$path');

  Future<Map<String, dynamic>> _request(
    String path, {
    Map<String, dynamic>? body,
    String? token,
    int? expectedStatus,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
    try {
      final url = _url(path);
      final pending = body == null
          ? _client.get(url, headers: headers)
          : _client.post(url, headers: headers, body: jsonEncode(body));
      final response = await pending.timeout(const Duration(seconds: 20));
      Object? data;
      try {
        data = jsonDecode(utf8.decode(response.bodyBytes));
      } on FormatException {
        // An unavailable service may return HTML or an empty body.
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = data is Map ? data['detail'] : null;
        if (response.statusCode >= 500 && response.statusCode != 503) {
          throw AuthException(
            'The server could not complete the request. Please try again.',
            statusCode: response.statusCode,
          );
        }
        if (detail is String)
          throw AuthException(detail, statusCode: response.statusCode);
        if (detail is List) {
          final messages = detail.whereType<Map>().map((error) {
            final location = error['loc'];
            final field = location is List && location.isNotEmpty
                ? '${location.last}: '
                : '';
            return '$field${error['msg'] ?? 'Invalid value.'}';
          }).toSet();
          if (messages.isNotEmpty)
            throw AuthException(
              messages.join('\n'),
              statusCode: response.statusCode,
            );
        }
        throw AuthException(
          'The request was rejected. Please check your details.',
          statusCode: response.statusCode,
        );
      }
      if ((expectedStatus != null && response.statusCode != expectedStatus) ||
          data is! Map<String, dynamic>) {
        throw const AuthException(
          'The server returned an unexpected response.',
        );
      }
      return data;
    } on TimeoutException {
      throw const AuthException(
        'The request timed out. Check your connection and try again.',
      );
    } on http.ClientException {
      throw const AuthException(
        'Cannot reach the server. Make sure the backend is running.',
      );
    }
  }

  Future<OtpChallenge> register({
    required String username,
    required String email,
    required String password,
    required bool privacyAccepted,
  }) async {
    final generation = ++_sessionGeneration;
    final data = await _request(
      '/api/auth/register',
      body: {
        'username': username.trim().toLowerCase(),
        'email': email.trim().toLowerCase(),
        'password': password,
        'privacy_accepted': privacyAccepted,
      },
    );
    _checkGeneration(generation);
    return OtpChallenge._parse(data, generation, DateTime.now());
  }

  void _checkGeneration(int generation) {
    if (generation != _sessionGeneration) {
      throw const AuthException('This sign-in was canceled. Please try again.');
    }
  }

  Future<OtpChallenge?> login({
    required String email,
    required String password,
  }) async {
    return _login(email, password, ++_sessionGeneration);
  }

  Future<OtpChallenge?> requestOtpAgain(
    OtpChallenge current,
    String identifier,
    String password, {
    bool startSession = true,
  }) {
    _checkGeneration(current._generation);
    return _login(
      identifier,
      password,
      current._generation,
      startSession: startSession,
    );
  }

  Future<OtpChallenge?> _login(
    String email,
    String password,
    int generation, {
    bool startSession = true,
  }) async {
    final requestedAt = DateTime.now();
    final data = await _request(
      '/api/auth/login',
      body: {'identifier': email.trim().toLowerCase(), 'password': password},
    );
    _checkGeneration(generation);
    if (data['verification_required'] == true) {
      return OtpChallenge._parse(data, generation, DateTime.now());
    }
    if (startSession) {
      await _acceptSession(data, requestedAt, generation);
    } else {
      _validateTokenResponse(data);
    }
    return null;
  }

  Future<void> verifyOtp(
    OtpChallenge challenge,
    String code, {
    bool startSession = true,
  }) async {
    _checkGeneration(challenge._generation);
    final started = DateTime.now();
    final data = await _request(
      '/api/auth/verify-otp',
      body: {'challenge_id': challenge.id, 'otp': code},
    );
    if (startSession) {
      await _acceptSession(data, started, challenge._generation);
    } else {
      _checkGeneration(challenge._generation);
      _validateTokenResponse(data);
    }
  }

  void _validateTokenResponse(Map<String, dynamic> data) {
    if (data['access_token'] is! String ||
        (data['access_token'] as String).isEmpty ||
        data['expires_in'] is! int ||
        (data['expires_in'] as int) <= 0) {
      throw const AuthException(
        'The server returned an invalid verification response.',
      );
    }
  }

  Future<void> _acceptSession(
    Map<String, dynamic> data,
    DateTime requestedAt,
    int generation,
  ) async {
    _checkGeneration(generation);
    final token = data['access_token'];
    final seconds = data['expires_in'];
    if (token is! String || token.isEmpty || seconds is! int || seconds <= 0) {
      throw const AuthException(
        'The server returned an invalid login response.',
      );
    }
    // Start before the request so network delays cannot extend the local lifetime.
    final expiresAt = requestedAt.add(Duration(seconds: seconds));
    // Verify the token against the protected endpoint before opening the dashboard.
    final profile = await _request('/api/auth/me', token: token);
    final user = AuthUser.fromJson(profile);
    if (generation != _sessionGeneration) {
      throw const AuthException('This sign-in was canceled. Please try again.');
    }
    final remaining = expiresAt.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      throw const AuthException('Your session expired. Please log in again.');
    }
    _saveSession(token, expiresAt);
    _initialized = true;
    _restoreError = null;
    _token = token;
    _user = user;
    _expiresAt = expiresAt;
    _expiryTimer?.cancel();
    _expiryTimer = Timer(remaining, logout);
    notifyListeners();
  }

  Future<http.Response> _authenticatedResponse(
    http.BaseRequest request, {
    required Duration timeout,
    required String failureMessage,
    required String timeoutMessage,
    required String connectionMessage,
  }) async {
    expireIfNeeded();
    final generation = _sessionGeneration;
    final token = _token;
    if (token == null || !isSignedIn) {
      throw const AuthException('Your session ended. Please log in again.');
    }
    request.headers['Authorization'] = 'Bearer $token';
    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
      if (generation != _sessionGeneration || !isSignedIn) {
        throw const AuthException('Your session ended. Please log in again.');
      }
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response;
      }
      if (response.statusCode >= 500) {
        throw AuthException(
          'This service is temporarily unavailable. Please try again.',
          statusCode: response.statusCode,
        );
      }
      String? message;
      try {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        if (request.url.path == '/api/translations' &&
            data is Map &&
            data['error_code'] == 'untranslatable_text') {
          throw AuthException(
            'No readable words to translate. Check the text and try again.',
            statusCode: response.statusCode,
          );
        }
        final detail = data is Map ? data['detail'] : null;
        if (detail is String) message = detail;
        if (detail is List) {
          message = detail
              .whereType<Map>()
              .map((item) => item['msg'])
              .whereType<String>()
              .join('\n');
        }
      } on FormatException {
        // Proxies can return non-JSON errors.
      }
      if (response.statusCode == 401 || response.statusCode == 403) logout();
      throw AuthException(
        message?.isNotEmpty == true
            ? message!
            : '$failureMessage (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    } on TimeoutException {
      throw AuthException(timeoutMessage);
    } on http.ClientException {
      throw AuthException(connectionMessage);
    }
  }

  Future<Map<String, dynamic>> _accountRequest(
    String path,
    Map<String, dynamic> body,
  ) async {
    expireIfNeeded();
    final token = _token;
    if (!isSignedIn || token == null) {
      throw const AuthException('Your session expired. Please log in again.');
    }
    try {
      return await _request(path, body: body, token: token);
    } on AuthException catch (error) {
      if (error.statusCode == 401 && _token == token) logout();
      rethrow;
    }
  }

  Future<String> requestPasswordReset(String email) async {
    final data = await _request(
      '/api/auth/forgot-password',
      body: {'email': email.trim().toLowerCase()},
      expectedStatus: 202,
    );
    return _recoveryMessage(data);
  }

  Future<String> resetPassword({
    required String email,
    required String otp,
    required String newPassword,
    required String confirmNewPassword,
  }) async {
    final data = await _request(
      '/api/auth/reset-password',
      body: {
        'email': email.trim().toLowerCase(),
        'otp': otp,
        'new_password': newPassword,
        'confirm_new_password': confirmNewPassword,
      },
      expectedStatus: 200,
    );
    return _recoveryMessage(data);
  }

  String _recoveryMessage(Map<String, dynamic> data) {
    final message = data['message'];
    if (message is String && message.trim().isNotEmpty) return message;
    throw const AuthException('The server returned an unexpected response.');
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final generation = _sessionGeneration;
    await _accountRequest('/api/account/password', {
      'current_password': currentPassword,
      'new_password': newPassword,
    });
    if (generation != _sessionGeneration || !isSignedIn) {
      throw const AuthException('Your session ended. Please log in again.');
    }
  }

  @override
  void dispose() {
    _sessionGeneration++;
    _expiryTimer?.cancel();
    _client.close();
    super.dispose();
  }

  void logout() {
    _sessionGeneration++;
    _removeSavedSession();
    _initialized = true;
    _restoring = false;
    _restoreError = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _token = null;
    _user = null;
    _expiresAt = null;
    notifyListeners();
  }
}
