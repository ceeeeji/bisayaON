@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web/web.dart' as web;

import 'package:bdr_wbts/services/auth_service.dart';

void main() {
  final key = 'bisayaON.session.v1:${AuthService.baseUrl}';
  const profile = {
    'id': 1,
    'username': 'test_user',
    'email': 'test@example.com',
    'role': 'user',
  };
  late AuthService auth;

  String savedSession(DateTime expiry, {String token = 'test-token'}) =>
      jsonEncode({
        'token': token,
        'expires_at': expiry.toUtc().toIso8601String(),
      });

  setUp(() => web.window.sessionStorage.removeItem(key));
  tearDown(() {
    auth.dispose();
    web.window.sessionStorage.removeItem(key);
  });

  test(
    'No saved session leaves login available without contacting the backend',
    () async {
      auth = AuthService.forTesting(
        client: MockClient((_) async => throw StateError('Unexpected request')),
      );
      await auth.restoreSession();
      expect(auth.initialized, isTrue);
      expect(auth.isSignedIn, isFalse);
      expect(auth.restoreError, isNull);
    },
  );

  test(
    'Reload verifies the saved bearer token before exposing the account',
    () async {
      final expiry = DateTime.now().add(const Duration(minutes: 5));
      final saved = savedSession(expiry);
      web.window.sessionStorage.setItem(key, saved);
      final response = Completer<http.Response>();
      auth = AuthService.forTesting(
        client: MockClient((request) {
          expect(request.url.path, '/api/auth/me');
          expect(request.headers['Authorization'], 'Bearer test-token');
          return response.future;
        }),
      );
      final restoring = auth.restoreSession();
      expect(auth.user, isNull);
      expect(auth.restoring, isTrue);
      response.complete(http.Response(jsonEncode(profile), 200));
      await restoring;
      expect(auth.user?.email, 'test@example.com');
      // Refresh must retain the original expiry, rather than issue another 30 minutes.
      expect(web.window.sessionStorage.getItem(key), saved);
    },
  );

  test(
    'Expired and malformed sessions are cleared without a backend request',
    () async {
      auth = AuthService.forTesting(
        client: MockClient((_) async => throw StateError('Unexpected request')),
      );
      for (final saved in [
        'broken json',
        '{}',
        savedSession(DateTime.now().subtract(const Duration(minutes: 1))),
      ]) {
        web.window.sessionStorage.setItem(key, saved);
        await auth.restoreSession();
        expect(auth.user, isNull);
        expect(web.window.sessionStorage.getItem(key), isNull);
        expect(auth.restoreError, isNull);
      }
    },
  );

  test('A rejected token is removed and cannot open the dashboard', () async {
    web.window.sessionStorage.setItem(
      key,
      savedSession(DateTime.now().add(const Duration(minutes: 5))),
    );
    auth = AuthService.forTesting(
      client: MockClient(
        (_) async => http.Response('{"detail":"Please log in again."}', 401),
      ),
    );
    await auth.restoreSession();
    expect(auth.isSignedIn, isFalse);
    expect(auth.restoreError, isNull);
    expect(web.window.sessionStorage.getItem(key), isNull);
  });

  test('Backend failure retains the session for a successful retry', () async {
    final saved = savedSession(DateTime.now().add(const Duration(minutes: 5)));
    web.window.sessionStorage.setItem(key, saved);
    var available = false;
    auth = AuthService.forTesting(
      client: MockClient(
        (_) async => available
            ? http.Response(jsonEncode(profile), 200)
            : http.Response('{"detail":"Unavailable"}', 503),
      ),
    );
    await auth.restoreSession();
    expect(auth.isSignedIn, isFalse);
    expect(auth.restoreError, isNotNull);
    expect(web.window.sessionStorage.getItem(key), saved);
    available = true;
    await auth.restoreSession();
    expect(auth.isSignedIn, isTrue);
    expect(auth.restoreError, isNull);
  });

  test(
    'Logout during verification cannot be undone by a late response',
    () async {
      web.window.sessionStorage.setItem(
        key,
        savedSession(DateTime.now().add(const Duration(minutes: 5))),
      );
      final response = Completer<http.Response>();
      auth = AuthService.forTesting(client: MockClient((_) => response.future));
      final restoring = auth.restoreSession();
      auth.logout();
      response.complete(http.Response(jsonEncode(profile), 200));
      await restoring;
      expect(auth.isSignedIn, isFalse);
      expect(web.window.sessionStorage.getItem(key), isNull);
    },
  );

  test(
    'Login saves only token and expiry; logout clears the saved session',
    () async {
      auth = AuthService.forTesting(
        client: MockClient((request) async {
          if (request.url.path == '/api/auth/login') {
            return http.Response(
              '{"access_token":"test-token","expires_in":1800}',
              200,
            );
          }
          return http.Response(jsonEncode(profile), 200);
        }),
      );
      await auth.login(
        email: 'test@example.com',
        password: 'fake-test-password',
      );
      final saved = jsonDecode(
        web.window.sessionStorage.getItem(key)!,
      ) as Map<String, dynamic>;
      expect(saved.keys.toSet(), {'token', 'expires_at'});
      expect(saved['token'], 'test-token');
      expect(auth.isSignedIn, isTrue);
      auth.logout();
      expect(auth.user, isNull);
      expect(web.window.sessionStorage.getItem(key), isNull);
    },
  );
}
