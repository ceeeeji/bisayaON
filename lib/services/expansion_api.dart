part of 'auth_service.dart';

class UserPreferences {
  const UserPreferences({
    this.darkMode = false,
    this.cebuanoToEnglish = true,
    this.showHistory = true,
  });
  final bool darkMode, cebuanoToEnglish, showHistory;
  factory UserPreferences.fromJson(Map<String, dynamic> data) =>
      UserPreferences(
        darkMode: data['dark_mode'] as bool,
        cebuanoToEnglish: data['default_translation_direction'] == 'ceb_to_en',
        showHistory: data['show_document_history'] as bool,
      );
}

class SavedTranslation {
  const SavedTranslation(this.id, this.result, this.createdAt, this.documentId);
  final int id;
  final int? documentId;
  final TranslationResult result;
  final DateTime createdAt;
  factory SavedTranslation.fromJson(Map<String, dynamic> data) =>
      SavedTranslation(
        data['id'] as int,
        TranslationResult(
          originalText: data['original_text'] as String,
          translatedText: data['translated_text'] as String,
          sourceLanguage: data['source_language'] as String,
          targetLanguage: data['target_language'] as String,
        ),
        DateTime.parse(data['created_at'] as String).toLocal(),
        data['document_id'] as int?,
      );
}

extension ExpansionApi on AuthService {
  Future<dynamic> _expansionRequest(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? query,
  }) async {
    final uri = _url(path);
    final request = http.Request(
      method,
      query == null ? uri : uri.replace(queryParameters: query),
    )..headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await _authenticatedResponse(
      request,
      timeout: const Duration(seconds: 20),
      failureMessage: 'Request failed',
      timeoutMessage: 'Request timed out. Try again.',
      connectionMessage: 'Could not reach the server.',
    );
    if (response.statusCode == 204) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const AuthException('The server returned invalid data.');
    }
  }

  Future<UserPreferences> getPreferences() async => UserPreferences.fromJson(
    await _expansionRequest('GET', '/api/account/settings')
        as Map<String, dynamic>,
  );
  Future<UserPreferences> updatePreferences(
    Map<String, dynamic> values,
  ) async => UserPreferences.fromJson(
    await _expansionRequest('PATCH', '/api/account/settings', body: values)
        as Map<String, dynamic>,
  );
  Future<List<SavedTranslation>> savedTranslations({
    int offset = 0,
    int limit = 25,
  }) async =>
      (await _expansionRequest(
            'GET',
            '/api/translations/history',
            query: {'offset': '$offset', 'limit': '$limit'},
          ) as List)
          .map((e) => SavedTranslation.fromJson(e as Map<String, dynamic>))
          .toList();
  // The current API paginates all translations but has no document filter.
  Future<List<SavedTranslation>> savedTranslationsForDocument(
    int documentId,
  ) async {
    const pageSize = 100;
    final matches = <SavedTranslation>[];
    var offset = 0;
    while (true) {
      final page = await savedTranslations(offset: offset, limit: pageSize);
      matches.addAll(page.where((row) => row.documentId == documentId));
      if (page.length < pageSize) return matches;
      offset += pageSize;
    }
  }

  Future<void> deleteSavedTranslation(int id) async {
    await _expansionRequest('DELETE', '/api/translations/history/$id');
  }

  Future<List<Map<String, dynamic>>> adminUsers(
    Map<String, String> query,
  ) async =>
      (await _expansionRequest('GET', '/api/admin/users', query: query) as List)
          .cast<Map<String, dynamic>>();
  Future<void> adminSetActive(int id, bool active) async {
    await _expansionRequest(
      'PATCH',
      '/api/admin/users/$id/status',
      body: {'is_active': active},
    );
  }

  Future<void> adminDeleteUser(int id) async {
    await _expansionRequest('DELETE', '/api/admin/users/$id');
  }

  Future<void> deleteOwnAccount(String currentPassword) async {
    await _expansionRequest(
      'DELETE',
      '/api/account',
      body: {'current_password': currentPassword},
    );
    logout();
  }

  Future<List<Map<String, dynamic>>> adminLogs(
    Map<String, String> query,
  ) async => (await _expansionRequest(
    'GET',
    '/api/admin/activity-logs',
    query: query,
  ) as List).cast<Map<String, dynamic>>();
}
