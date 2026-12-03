part of 'auth_service.dart';

class TranslationResult {
  const TranslationResult({
    required this.originalText,
    required this.translatedText,
    required this.sourceLanguage,
    required this.targetLanguage,
  });

  final String originalText;
  final String translatedText;
  final String sourceLanguage;
  final String targetLanguage;
}

extension TextToolsApi on AuthService {
  Future<http.Response> _textToolRequest(
    String path,
    Map<String, dynamic> body, {
    required Duration timeout,
    required String accept,
  }) {
    final request = http.Request('POST', _url(path))
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = accept
      ..body = jsonEncode(body);
    return _authenticatedResponse(
      request,
      timeout: timeout,
      failureMessage: 'The request failed',
      timeoutMessage: 'The request timed out. Please try again.',
      connectionMessage:
          'Could not reach the server. Please check your connection.',
    );
  }

  Future<TranslationResult> translateText({
    required String text,
    required String sourceLanguage,
    required String targetLanguage,
    bool saveHistory = false,
    int? documentId,
  }) async {
    _validateToolText(text, 20000);
    _validateTranslationInput(text);
    if (!const ['en', 'ceb'].contains(sourceLanguage) ||
        !const ['en', 'ceb'].contains(targetLanguage) ||
        sourceLanguage == targetLanguage) {
      throw const AuthException(
        'Choose English to Cebuano or Cebuano to English.',
      );
    }
    final response = await _textToolRequest(
      '/api/translations',
      {
        'text': text,
        'source_language': sourceLanguage,
        'target_language': targetLanguage,
        if (saveHistory) 'save_history': true,
        if (saveHistory && documentId != null) 'document_id': documentId,
      },
      timeout: const Duration(seconds: 90),
      accept: 'application/json',
    );
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (response.statusCode == 200 &&
          data is Map<String, dynamic> &&
          data['source_language'] == sourceLanguage &&
          data['target_language'] == targetLanguage &&
          data['original_text'] is String &&
          data['translated_text'] is String &&
          (data['translated_text'] as String).trim().isNotEmpty) {
        return TranslationResult(
          originalText: data['original_text'] as String,
          translatedText: data['translated_text'] as String,
          sourceLanguage: sourceLanguage,
          targetLanguage: targetLanguage,
        );
      }
    } on FormatException {
      // A proxy can return HTML even for a successful response.
    }
    throw const AuthException(
      'The server returned an invalid translation. Please try again.',
    );
  }

  // Only reject clearly unusable input. Language/meaning detection belongs to
  // the translation service so real names and short Cebuano signs still work.
  void _validateTranslationInput(String text) {
    final letters = RegExp(r'[A-Za-zÀ-ÖØ-öø-ÿ]').allMatches(text).length;
    if (letters == 0) {
      throw const AuthException(
        'No words to translate. Check the text and try again.',
      );
    }
    final characters = text
        .trim()
        .runes
        .where(
          (rune) => (rune >= 65 && rune <= 90) || (rune >= 97 && rune <= 122),
        )
        .map((rune) => String.fromCharCode(rune).toLowerCase())
        .toList();
    if (characters.length >= 6 && characters.toSet().length == 1) {
      throw const AuthException(
        'No readable words found. Check the text and try again.',
      );
    }
  }

  Future<Uint8List> generateSpeech(String text) async {
    _validateToolText(text, 2000);
    final response = await _textToolRequest(
      '/api/tts',
      {'text': text},
      timeout: const Duration(minutes: 3),
      accept: 'audio/wav',
    );
    final bytes = response.bodyBytes;
    final type = response.headers['content-type']
        ?.split(';')
        .first
        .trim()
        .toLowerCase();
    if (response.statusCode != 200 ||
        type != 'audio/wav' ||
        bytes.length < 12 ||
        ascii.decode(bytes.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
        ascii.decode(bytes.sublist(8, 12), allowInvalid: true) != 'WAVE') {
      throw const AuthException(
        'The server returned invalid audio. Please generate it again.',
      );
    }
    return bytes;
  }

  void _validateToolText(String text, int limit) {
    if (text.trim().isEmpty) {
      throw const AuthException('Enter some text first.');
    }
    if (text.runes.length > limit) {
      throw AuthException('Use at most $limit characters.');
    }
  }
}
