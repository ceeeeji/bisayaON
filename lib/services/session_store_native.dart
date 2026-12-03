// First Android prototype: keep credentials only in process memory.
// No token is written to disk. Closing the process requires a new login.
final Map<String, String> _sessions = {};
String? readSession(String key) => _sessions[key];
void writeSession(String key, String value) { _sessions[key] = value; }
void removeSession(String key) { _sessions.remove(key); }
