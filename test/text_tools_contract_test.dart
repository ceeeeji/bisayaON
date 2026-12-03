@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';

import 'package:bdr_wbts/services/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web/web.dart' as web;

void main() {
  late AuthService auth;
  final sessionKey = 'bisayaON.session.v1:${AuthService.baseUrl}';
  http.Response json(Object data, [int status = 200]) =>
      http.Response(jsonEncode(data), status);

  Future<void> signedIn(
    Future<http.Response> Function(http.Request) handler,
  ) async {
    auth = AuthService.forTesting(
      client: MockClient((request) async {
        if (request.url.path == '/api/auth/login') {
          return json({'access_token': 'fixture-token', 'expires_in': 1800});
        }
        if (request.url.path == '/api/auth/me') {
          return json({
            'id': 1,
            'username': 'reader',
            'email': 'reader@example.com',
            'role': 'user',
          });
        }
        expect(request.method, 'POST');
        expect(request.headers['Authorization'], 'Bearer fixture-token');
        expect(request.headers['Content-Type'], 'application/json');
        return handler(request);
      }),
    );
    await auth.login(email: 'reader@example.com', password: 'fixture');
  }

  setUp(() => web.window.sessionStorage.removeItem(sessionKey));
  tearDown(() {
    auth.dispose();
    web.window.sessionStorage.removeItem(sessionKey);
  });

  for (final direction in [('en', 'ceb'), ('ceb', 'en')]) {
    test(
      'translation sends ${direction.$1} to ${direction.$2} with bearer',
      () async {
        await signedIn((request) async {
          expect(request.url.path, '/api/translations');
          expect(jsonDecode(request.body), {
            'text': 'Some text',
            'source_language': direction.$1,
            'target_language': direction.$2,
          });
          return json({
            'original_text': 'Some text',
            'translated_text': 'Result',
            'source_language': direction.$1,
            'target_language': direction.$2,
          });
        });
        final result = await auth.translateText(
          text: 'Some text',
          sourceLanguage: direction.$1,
          targetLanguage: direction.$2,
        );
        expect(result.translatedText, 'Result');
        expect(result.targetLanguage, direction.$2);
      },
    );
  }

  test('saved scan translation is linked and retrievable across history pages', () async {
    final requests = <String>[];
    auth = AuthService.forTesting(client: MockClient((request) async {
      if (request.url.path == '/api/auth/login') {
        return json({'access_token': 'fixture-token', 'expires_in': 1800});
      }
      if (request.url.path == '/api/auth/me') {
        return json({'id': 1, 'username': 'reader',
          'email': 'reader@example.com', 'role': 'user'});
      }
      expect(request.headers['Authorization'], 'Bearer fixture-token');
      requests.add(request.url.path);
      if (request.url.path == '/api/translations') {
        expect(jsonDecode(request.body), {
          'text': 'Please enter.', 'source_language': 'en',
          'target_language': 'ceb', 'save_history': true, 'document_id': 9,
        });
        return json({'original_text': 'Please enter.',
          'translated_text': 'Palihug sulod.',
          'source_language': 'en', 'target_language': 'ceb'});
      }
      expect(request.url.path, '/api/translations/history');
      final offset = int.parse(request.url.queryParameters['offset']!);
      expect(request.url.queryParameters['limit'], '100');
      return json(List.generate(offset == 0 ? 100 : 1, (index) => {
        'id': offset + index + 1,
        'document_id': offset == 100 || index == 0 ? 9 : 2,
        'original_text': 'Please enter.',
        'translated_text': 'Palihug sulod.',
        'source_language': 'en', 'target_language': 'ceb',
        'created_at': '2026-11-27T00:00:00Z',
      }));
    }));
    await auth.login(email: 'reader@example.com', password: 'fixture');
    await auth.translateText(text: 'Please enter.',
      sourceLanguage: 'en', targetLanguage: 'ceb',
      saveHistory: true, documentId: 9);
    final matches = await auth.savedTranslationsForDocument(9);
    expect(matches.map((row) => row.id), [1, 101]);
    expect(requests, ['/api/translations',
      '/api/translations/history', '/api/translations/history']);
  });

  test('TTS sends text only and preserves WAV bytes', () async {
    final bytes = [
      ...ascii.encode('RIFF'),
      4,
      0,
      0,
      0,
      ...ascii.encode('WAVE'),
    ];
    await signedIn((request) async {
      expect(request.url.path, '/api/tts');
      expect(jsonDecode(request.body), {'text': 'Maayong adlaw.'});
      expect(request.headers['Accept'], 'audio/wav');
      return http.Response.bytes(
        bytes,
        200,
        headers: {'content-type': 'audio/wav'},
      );
    });
    expect(await auth.generateSpeech('Maayong adlaw.'), bytes);
  });

  test('backend limits and whitespace reject before sending', () async {
    await signedIn((_) async => throw StateError('No request expected'));
    await expectLater(auth.generateSpeech(' '), throwsA(isA<AuthException>()));
    await expectLater(
      auth.generateSpeech('a' * 2001),
      throwsA(isA<AuthException>()),
    );
    await expectLater(
      auth.translateText(
        text: 'a' * 20001,
        sourceLanguage: 'en',
        targetLanguage: 'ceb',
      ),
      throwsA(isA<AuthException>()),
    );
  });

  test('backend 429, 503 and validation messages remain visible', () async {
    final responses = [
      json({'detail': 'Translation service busy.'}, 429),
      json({'detail': 'The text-to-speech model could not be loaded.'}, 503),
      json({
        'detail': [
          {
            'loc': ['body', 'text'],
            'msg': 'Text is too long.',
          },
        ],
      }, 422),
    ];
    await signedIn((_) async => responses.removeAt(0));
    await expectLater(
      auth.translateText(
        text: 'Hello',
        sourceLanguage: 'en',
        targetLanguage: 'ceb',
      ),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          'Translation service busy.',
        ),
      ),
    );
    await expectLater(
      auth.generateSpeech('Maayong adlaw'),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          'The text-to-speech model could not be loaded.',
        ),
      ),
    );
    await expectLater(
      auth.generateSpeech('Maayong adlaw'),
      throwsA(
        isA<AuthException>().having(
          (e) => e.message,
          'message',
          'Text is too long.',
        ),
      ),
    );
    expect(auth.isSignedIn, isTrue);
  });

  test('successful JSON response cannot be mistaken for audio', () async {
    await signedIn((_) async => json({'message': 'unavailable'}));
    await expectLater(
      auth.generateSpeech('Maayong adlaw'),
      throwsA(isA<AuthException>()),
    );
  });

  test('logout rejects late results', () async {
    final response = Completer<http.Response>();
    final started = Completer<void>();
    await signedIn((_) {
      started.complete();
      return response.future;
    });
    final pending = auth.translateText(
      text: 'Hello',
      sourceLanguage: 'en',
      targetLanguage: 'ceb',
    );
    final assertion = expectLater(pending, throwsA(isA<AuthException>()));
    await started.future;
    auth.logout();
    response.complete(
      json({
        'source_language': 'en',
        'target_language': 'ceb',
        'original_text': 'Hello',
        'translated_text': 'Kumusta',
      }),
    );
    await assertion;
    expect(auth.isSignedIn, isFalse);
  });

  test('401 clears the session', () async {
    await signedIn((_) async => json({'detail': 'Token expired.'}, 401));
    await expectLater(
      auth.generateSpeech('Hello'),
      throwsA(isA<AuthException>()),
    );
    expect(auth.isSignedIn, isFalse);
    expect(web.window.sessionStorage.getItem(sessionKey), isNull);
  });
}
