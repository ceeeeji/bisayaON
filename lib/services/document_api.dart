part of 'auth_service.dart';

class OcrDocument {
  OcrDocument._(Map<String, dynamic> data)
    : id = data['id'] as int,
      ownerId = data['owner_user_id'] as int,
      scanType = data['scan_type'] as String?,
      originalText = data['original_ocr_text'] as String,
      editedText = data['edited_ocr_text'] as String,
      scanWarnings = (data['ocr_warnings'] is List)
          ? (data['ocr_warnings'] as List).whereType<String>().toList()
          : const [],
      imageStored = data['image_stored'] as bool,
      filename = data['original_filename'] as String?,
      imageMimeType = data['image_mime_type'] as String?,
      createdAt = DateTime.parse(data['created_at'] as String),
      updatedAt = DateTime.parse(data['updated_at'] as String);

  final int id, ownerId;
  final String? scanType;
  final String originalText, editedText;

  /// Optional backend observations; absent in the current document contract.
  final List<String> scanWarnings;
  final bool imageStored;
  final String? filename, imageMimeType;
  final DateTime createdAt, updatedAt;
  String get title => filename ?? 'Document $id';
  String get scanTypeLabel => switch (scanType) {
    'signage' => 'Signage',
    'document' => 'Document',
    _ => 'Type unknown',
  };
}

extension DocumentApi on AuthService {
  Future<http.Response> _documentResponse(
    http.BaseRequest request, {
    bool extracting = false,
  }) async {
    return _authenticatedResponse(
      request,
      timeout: extracting
          ? const Duration(minutes: 3)
          : const Duration(seconds: 30),
      failureMessage: 'Document request failed',
      timeoutMessage: extracting
          ? 'Scanning took too long. Check your history before trying again.'
          : 'The request timed out. Refresh the document to check its latest state.',
      connectionMessage: extracting
          ? 'Connection lost. Check your history before trying again.'
          : 'Could not reach the server. Please check your connection.',
    );
  }

  Future<OcrDocument> extractDocument(
    String filename,
    Uint8List bytes, {
    required bool storeImage,
    required String scanType,
  }) async {
    final request = http.MultipartRequest('POST', _url('/api/documents'))
      ..fields['store_image'] = storeImage.toString()
      ..fields['scan_type'] = scanType
      ..files.add(
        http.MultipartFile.fromBytes('file', bytes, filename: filename),
      );
    final response = await _documentResponse(request, extracting: true);
    return OcrDocument._(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<List<OcrDocument>> listDocuments() async {
    final response = await _documentResponse(
      http.Request('GET', _url('/api/documents')),
    );
    final rows = jsonDecode(utf8.decode(response.bodyBytes)) as List;
    return rows
        .map((row) => OcrDocument._(row as Map<String, dynamic>))
        .toList();
  }

  Future<OcrDocument> readDocument(int id) async {
    final response = await _documentResponse(
      http.Request('GET', _url('/api/documents/$id')),
    );
    return OcrDocument._(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<Uint8List> readDocumentImage(int id) async {
    final response = await _documentResponse(
      http.Request('GET', _url('/api/documents/$id/image')),
    );
    return response.bodyBytes;
  }

  Future<OcrDocument> saveDocumentText(int id, String editedText) async {
    final request = http.Request('PATCH', _url('/api/documents/$id'))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode({'edited_ocr_text': editedText});
    final response = await _documentResponse(request);
    return OcrDocument._(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
    );
  }

  Future<void> deleteDocument(int id) async {
    await _documentResponse(http.Request('DELETE', _url('/api/documents/$id')));
  }
}
