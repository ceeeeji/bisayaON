@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:bdr_wbts/services/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web/web.dart' as web;

void main() {
  const profile = {
    'id': 1,
    'username': 'reader',
    'email': 'reader@example.com',
    'role': 'user',
  };
  const bearer = {'access_token': 'test-token', 'expires_in': 1800};
  final key = 'bisayaON.session.v1:${AuthService.baseUrl}';
  late AuthService service;

  http.Response reply(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status);
  Map<String, dynamic> challenge(String purpose, int id) => {
    'verification_required': true,
    'challenge_id': id,
    'purpose': purpose,
    'expires_in': 600,
    'resend_available_in': 60,
    'message': 'Check your email.',
  };

  setUp(() => web.window.sessionStorage.removeItem(key));
  tearDown(() {
    service.dispose();
    web.window.sessionStorage.removeItem(key);
  });

  for (final purpose in ['registration', 'dormant_login']) {
    test(
      '$purpose waits for OTP and a verified profile before opening a session',
      () async {
        var logins = 0;
        service = AuthService.forTesting(
          client: MockClient((request) async {
            final path = request.url.path;
            if (path == '/api/auth/me') {
              expect(request.headers['Authorization'], 'Bearer test-token');
              expect(service.isSignedIn, isFalse);
              return reply(profile);
            }
            final body = jsonDecode(request.body);
            if (path == '/api/auth/register') {
              expect(body.keys.toSet(), {
                'username',
                'email',
                'password',
                'privacy_accepted',
              });
              return reply(challenge(purpose, 42), 201);
            }
            if (path == '/api/auth/login') {
              expect(body, {
                'identifier': 'reader@example.com',
                'password': 'fixture',
              });
              logins++;
              return reply(
                challenge(
                  purpose,
                  purpose == 'registration' || logins > 1 ? 43 : 42,
                ),
              );
            }
            expect(path, '/api/auth/verify-otp');
            expect(body, {'challenge_id': 43, 'otp': '004281'});
            return reply(bearer);
          }),
        );
        final initial = purpose == 'registration'
            ? await service.register(
                username: 'reader',
                email: 'reader@example.com',
                password: 'fixture',
                privacyAccepted: true,
              )
            : (await service.login(
                email: 'reader@example.com',
                password: 'fixture',
              ))!;
        expect(initial.purpose, purpose);
        expect(service.isSignedIn, isFalse);
        expect(web.window.sessionStorage.getItem(key), isNull);
        final next = await service.requestOtpAgain(
          initial,
          'reader@example.com',
          'fixture',
        );
        await service.verifyOtp(next!, '004281');
        expect(service.isSignedIn, isTrue);
        expect(service.user?.email, profile['email']);
      },
    );
  }

  test(
    'document scan types use multipart and preserve original OCR text',
    () async {
      final bytes = Uint8List.fromList([0, 2, 127, 255]);
      for (final scanType in ['signage', 'document']) {
        for (final store in [false, true]) {
          final row = {
            'id': 10,
            'owner_user_id': 1,
            'scan_type': scanType,
            'original_ocr_text': 'ABLI\n',
            'edited_ocr_text': 'ABLI\n',
            'image_stored': store,
            'original_filename': 'sign.png',
            'image_mime_type': 'image/png',
            'created_at': '2026-11-14T00:00:00Z',
            'updated_at': '2026-11-14T00:00:00Z',
          };
          service = AuthService.forTesting(
            client: MockClient((request) async {
              if (request.url.path == '/api/auth/login') return reply(bearer);
              expect(request.headers['Authorization'], 'Bearer test-token');
              if (request.url.path == '/api/auth/me') return reply(profile);
              if (request.method == 'POST') {
                expect(request.url.path, '/api/documents');
                expect(
                  request.headers['Content-Type'],
                  startsWith('multipart/form-data; boundary='),
                );
                final multipart = latin1.decode(request.bodyBytes);
                expect(
                  multipart,
                  contains('name="store_image"\r\n\r\n$store\r\n'),
                );
                expect(
                  multipart,
                  contains('name="scan_type"\r\n\r\n$scanType\r\n'),
                );
                expect(multipart, contains('name="file"; filename="sign.png"'));
                expect(multipart, contains(latin1.decode(bytes)));
                return reply(row, 201);
              }
              if (request.url.path == '/api/documents') return reply([row]);
              if (request.url.path.endsWith('/image')) {
                expect(store, true);
                return http.Response.bytes(
                  bytes,
                  200,
                  headers: {'content-type': 'image/png'},
                );
              }
              expect(request.url.path, '/api/documents/10');
              if (request.method == 'PATCH') {
                expect(jsonDecode(request.body), {'edited_ocr_text': 'Abli'});
                return reply({...row, 'edited_ocr_text': 'Abli'});
              }
              if (request.method == 'DELETE') return http.Response('', 204);
              return reply(row);
            }),
          );
          await service.login(email: 'reader@example.com', password: 'fixture');
          final document = await service.extractDocument(
            'sign.png',
            bytes,
            storeImage: store,
            scanType: scanType,
          );
          expect(document.imageStored, store);
          expect(document.scanType, scanType);
          expect(
            document.scanTypeLabel,
            scanType == 'signage' ? 'Signage' : 'Document',
          );
          expect((await service.listDocuments()).single.id, document.id);
          expect(
            (await service.readDocument(document.id)).editedText,
            'ABLI\n',
          );
          if (document.imageStored) {
            expect(
              await service.readDocumentImage(document.id),
              orderedEquals(bytes),
            );
          }
          final updated = await service.saveDocumentText(document.id, 'Abli');
          expect(updated.originalText, 'ABLI\n');
          expect(updated.editedText, 'Abli');
          await service.deleteDocument(document.id);
          service.logout();
          if (!store) service.dispose();
        }
      }
    },
  );

  test('older history records with null scan type remain readable', () async {
    service = AuthService.forTesting(
      client: MockClient((request) async {
        if (request.url.path == '/api/auth/login') return reply(bearer);
        if (request.url.path == '/api/auth/me') return reply(profile);
        expect(request.headers['Authorization'], 'Bearer test-token');
        expect(request.url.path, '/api/documents');
        return reply([
          {
            'id': 11,
            'owner_user_id': 1,
            'scan_type': null,
            'original_ocr_text': 'OLD',
            'edited_ocr_text': 'OLD',
            'image_stored': false,
            'original_filename': null,
            'image_mime_type': null,
            'created_at': '2026-11-14T00:00:00Z',
            'updated_at': '2026-11-14T00:00:00Z',
          },
        ]);
      }),
    );
    await service.login(email: 'reader@example.com', password: 'fixture');
    final oldDocument = (await service.listDocuments()).single;
    expect(oldDocument.scanType, isNull);
    expect(oldDocument.scanTypeLabel, 'Type unknown');
  });

  test('login surfaces the backend OTP lockout response', () async {
    const lockout =
        'Too many incorrect verification attempts. Please try again in 60 second(s).';
    service = AuthService.forTesting(
      client: MockClient((_) async => reply({'detail': lockout}, 429)),
    );
    await expectLater(
      service.login(email: 'reader@example.com', password: 'fixture'),
      throwsA(
        isA<AuthException>()
            .having((e) => e.statusCode, 'status', 429)
            .having((e) => e.message, 'detail', lockout),
      ),
    );
    expect(service.isSignedIn, false);
  });
}
