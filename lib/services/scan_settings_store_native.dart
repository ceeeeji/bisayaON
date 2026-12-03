import 'package:flutter/services.dart';

const _storage = MethodChannel('bisayaon/scan_settings');
Future<String?> readScanSetting(String key) =>
    _storage.invokeMethod<String>('read', key);
Future<void> writeScanSetting(String key, String value) =>
    _storage.invokeMethod<void>('write', {'key': key, 'value': value});
