import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureTokenStore {
  const SecureTokenStore();
  static const _store = FlutterSecureStorage();
  static const _key = 'auth.token';
  Future<String?> read() => _store.read(key: _key);
  Future<void> write(String value) => _store.write(key: _key, value: value);
  Future<void> delete() => _store.delete(key: _key);
}
