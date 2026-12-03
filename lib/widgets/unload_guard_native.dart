class UnloadGuard {
  UnloadGuard(bool Function() isDirty);
  void start() {}
  void stop() {}
}
