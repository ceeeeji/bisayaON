import 'package:web/web.dart' as web;

Future<String?> readScanSetting(String key) async =>
    web.window.localStorage.getItem(key);
Future<void> writeScanSetting(String key, String value) async =>
    web.window.localStorage.setItem(key, value);
