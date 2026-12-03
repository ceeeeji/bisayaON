@TestOn('browser')
library;

import 'dart:convert';

import 'package:bdr_wbts/services/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'recovery uses two public endpoints and leaves the user signed out',
    () async {
      const email = 'reader@example.com';
      const password = '  NewPassword123  ';
      final paths = <String>[];
      final auth = AuthService.forTesting(
        client: MockClient((request) async {
          paths.add(request.url.path);
          expect(request.method, 'POST');
          expect(request.headers['Authorization'], isNull);
          final body = jsonDecode(request.body);
          if (request.url.path == '/api/auth/forgot-password') {
            expect(body, {'email': email});
            return http.Response(
              '{"message":"Check your email if eligible."}',
              202,
            );
          }
          expect(request.url.path, '/api/auth/reset-password');
          expect(body, {
            'email': email,
            'otp': '001234',
            'new_password': password,
            'confirm_new_password': password,
          });
          return http.Response('{"message":"You can now sign in."}', 200);
        }),
      );
      addTearDown(auth.dispose);
      expect(
        await auth.requestPasswordReset(' Reader@example.com '),
        'Check your email if eligible.',
      );
      expect(
        await auth.resetPassword(
          email: email,
          otp: '001234',
          newPassword: password,
          confirmNewPassword: password,
        ),
        'You can now sign in.',
      );
      expect(auth.isSignedIn, isFalse);
      expect(paths, ['/api/auth/forgot-password', '/api/auth/reset-password']);
    },
  );

  test('surfaces backend cooldown and invalid-code errors', () async {
    final auth = AuthService.forTesting(
      client: MockClient(
        (request) async => request.url.path.endsWith('/forgot-password')
            ? http.Response('{"detail":"Try again in 45 seconds."}', 429)
            : http.Response('{"detail":"Invalid or expired code."}', 400),
      ),
    );
    addTearDown(auth.dispose);
    await expectLater(
      auth.requestPasswordReset('reader@example.com'),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          'Try again in 45 seconds.',
        ),
      ),
    );
    await expectLater(
      auth.resetPassword(
        email: 'reader@example.com',
        otp: '000000',
        newPassword: 'new password',
        confirmNewPassword: 'new password',
      ),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          'Invalid or expired code.',
        ),
      ),
    );
    expect(auth.isSignedIn, isFalse);
  });
}
