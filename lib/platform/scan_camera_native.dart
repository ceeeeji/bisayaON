import 'dart:typed_data';

import 'package:flutter/services.dart';

const bool cameraCaptureAvailable = true;
const _camera = MethodChannel('bisayaon/camera');
Future<Uint8List?> captureScanPhoto() =>
    _camera.invokeMethod<Uint8List>('capture');
