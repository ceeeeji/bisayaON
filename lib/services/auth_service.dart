import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

class AuthException implements Exception {
  const AuthException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

class AuthUser {
  const AuthUser({required this.id, required this.username, required this.email, required this.role});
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

class AuthService extends ChangeNotifier {
  AuthService._() : _client = http.Client();

  @visibleForTesting
  AuthService.forTesting({required http.Client client}) : _client = client;
  static final instance = AuthService._();
  static const baseUrl = String.fromEnvironment(
    'API_BASE_URL', defaultValue: 'http://127.0.0.1:8000',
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
      web.window.sessionStorage.removeItem(_storageKey);
    } catch (_) {
      // Storage may be disabled. Always clear the in-memory session too.
    }
  }

  void _saveSession(String token, DateTime expiresAt) {
    try {
      web.window.sessionStorage.setItem(_storageKey, jsonEncode({
        'token': token,
        'expires_at': expiresAt.toUtc().toIso8601String(),
      }));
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
        saved = web.window.sessionStorage.getItem(_storageKey);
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

  bool get isSignedIn => _user != null && _token != null &&
      _expiresAt != null && DateTime.now().isBefore(_expiresAt!);
  AuthUser? get user => isSignedIn ? _user : null;

  void expireIfNeeded() {
    if (_token != null && !isSignedIn) logout();
  }

  Uri _url(String path) => Uri.parse('${baseUrl.replaceAll(RegExp(r'/+$'), '')}$path');

  Future<Map<String, dynamic>> _request(
    String path, {Map<String, dynamic>? body, String? token}
  ) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      if (body != null) 'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
    try {
      final response = await (body == null
          ? _client.get(_url(path), headers: headers)
          : _client.post(_url(path), headers: headers, body: jsonEncode(body)))
          .timeout(const Duration(seconds: 20));
      Map<String, dynamic>? data;
      try {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic>) data = decoded;
      } on FormatException {
        // A proxy or unavailable server may return a non-JSON response.
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode >= 500) {
          throw const AuthException('The server could not complete the request. Please try again.');
        }
        final detail = data?['detail'];
        if (detail is String) throw AuthException(detail, statusCode: response.statusCode);
        if (detail is List) {
          final messages = detail.whereType<Map>().map((error) {
            final location = error['loc'];
            final field = location is List && location.isNotEmpty ? '${location.last}: ' : '';
            return '$field${error['msg'] ?? 'Invalid value.'}';
          }).toSet();
          if (messages.isNotEmpty) throw AuthException(messages.join('\n'), statusCode: response.statusCode);
        }
        throw AuthException('The request was rejected. Please check your details.', statusCode: response.statusCode);
      }
      if (data == null) throw const AuthException('The server returned an unexpected response.');
      return data;
    } on TimeoutException {
      throw const AuthException('The request timed out. Check your connection and try again.');
    } on http.ClientException {
      throw const AuthException('Cannot reach the server. Make sure the backend is running.');
    }
  }

  Future<void> register({required String username, required String email,
      required String password, required bool privacyAccepted}) async {
    await _request('/api/auth/register', body: {
      'username': username.trim().toLowerCase(),
      'email': email.trim().toLowerCase(),
      'password': password,
      'privacy_accepted': privacyAccepted,
    });
  }

  Future<void> login({required String email, required String password}) async {
    final generation = ++_sessionGeneration;
    final requestedAt = DateTime.now();
    final data = await _request('/api/auth/login', body: {
      'email': email.trim().toLowerCase(), 'password': password,
    });
    final token = data['access_token'];
    final seconds = data['expires_in'];
    if (token is! String || token.isEmpty || seconds is! int || seconds <= 0) {
      throw const AuthException('The server returned an invalid login response.');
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

  Future<Map<String, dynamic>> _accountRequest(
    String path, Map<String, dynamic> body,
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

  Future<void> changePassword({required String currentPassword,
      required String newPassword}) async {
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
