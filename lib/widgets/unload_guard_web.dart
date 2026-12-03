import 'dart:js_interop';
import 'package:web/web.dart' as web;
class UnloadGuard {
  UnloadGuard(this.isDirty);
  final bool Function() isDirty;
  late final JSFunction _handler = ((web.Event event) {
    if (isDirty()) {
      event.preventDefault();
      (event as web.BeforeUnloadEvent).returnValue = ' ';
    }
  }).toJS;
  void start() => web.window.addEventListener('beforeunload', _handler);
  void stop() => web.window.removeEventListener('beforeunload', _handler);
}
