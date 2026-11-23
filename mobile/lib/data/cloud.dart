// عميل Supabase صغير للمزامنة السحابية: تسجيل الدخول، الجداول (PostgREST) والصور (Storage).
// نفس الطلبات بالكمبيوتر (plant_data/cloud.py). ما في أي مفتاح سرّي بالتطبيق: رابط المشروع والمفتاح
// العام (anon key) بيدخّلهم المستخدم وبينحفظوا بملف، والصلاحيات كلها من Row Level Security بالسيرفر.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class CloudException implements Exception {
  CloudException(this.message, {this.status, this.retryable = true});

  final String message;
  final int? status;
  final bool retryable;

  @override
  String toString() => message;
}

/// ما في إنترنت (أو السيرفر مش واصل).
class OfflineException extends CloudException {
  OfflineException(super.message);
}

/// لازم تسجيل دخول من جديد.
class AuthRequiredException extends CloudException {
  AuthRequiredException([super.message = 'Sign in again to sync']) : super(status: 401, retryable: false);
}

/// سيرفر اختبار على نفس الجهاز (أو الكمبيوتر من المحاكي) بس بيقبل http.
const localHosts = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};

/// الرابط لازم يكون https (إلا سيرفر اختبار محلي). بيرجّعه بدون / بالآخر.
String checkUrl(String url) {
  var u = url.trim();
  while (u.endsWith('/')) {
    u = u.substring(0, u.length - 1);
  }
  final p = Uri.tryParse(u);
  if (p != null && p.host.isNotEmpty && (p.scheme == 'https' || (p.scheme == 'http' && localHosts.contains(p.host)))) {
    return u;
  }
  throw const FormatException('The Supabase URL must start with https://');
}

/// الجلسة (access + refresh token) بملف جوا مجلد التطبيق الخاص.
class SessionStore {
  SessionStore(this.file);

  final File file;

  Map<String, dynamic>? load() {
    try {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  void save(Map<String, dynamic>? session) {
    if (session == null) {
      if (file.existsSync()) file.deleteSync();
      return;
    }
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(session), flush: true);
    tmp.renameSync(file.path);
  }
}

class SupabaseClient {
  SupabaseClient(String url, String anonKey, this.store, {http.Client? client, this.timeout = const Duration(seconds: 20)})
      : url = checkUrl(url),
        key = anonKey.trim(),
        _http = client ?? http.Client() {
    session = store.load();
  }

  final String url, key;
  final SessionStore store;
  final Duration timeout;
  final http.Client _http;
  Map<String, dynamic>? session;

  String? get userId => (session?['user'] as Map?)?['id'] as String?;
  String? get email => (session?['user'] as Map?)?['email'] as String?;

  void close() => _http.close();

  // ---------------------------------------------------------------- الحساب
  void _setSession(Map<String, dynamic> s) {
    if (!s.containsKey('expires_at') && s['expires_in'] != null) {
      s['expires_at'] = DateTime.now().millisecondsSinceEpoch ~/ 1000 + (s['expires_in'] as num).toInt();
    }
    session = s;
    store.save(s);
  }

  Future<Map<String, dynamic>> _authCall(String path, Map<String, dynamic> body) async {
    final r = await _send('POST', Uri.parse('$url/auth/v1$path'), body: jsonEncode(body), auth: false);
    final data = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode >= 400) {
      final msg = data['msg'] ?? data['error_description'] ?? data['message'] ?? r.reasonPhrase ?? 'error';
      throw CloudException('$msg', status: r.statusCode, retryable: r.statusCode >= 500);
    }
    return data;
  }

  /// حساب جديد. false = لازم يأكّد الإيميل أول (ما في جلسة لسا).
  Future<bool> signUp(String email, String password) async {
    final data = await _authCall('/signup', {'email': email.trim(), 'password': password});
    if (data['access_token'] == null) return false;
    _setSession(data);
    return true;
  }

  Future<void> signIn(String email, String password) async =>
      _setSession(await _authCall('/token?grant_type=password', {'email': email.trim(), 'password': password}));

  Future<void> signOut() async {
    if (session != null) {
      try {
        await _send('POST', Uri.parse('$url/auth/v1/logout'), refresh: false);
      } on CloudException {
        // حتى بدون إنترنت منطلع من الحساب على هالجهاز
      }
    }
    session = null;
    store.save(null);
  }

  Future<void> refresh() async {
    final token = session?['refresh_token'] as String?;
    if (token == null) throw AuthRequiredException();
    try {
      _setSession(await _authCall('/token?grant_type=refresh_token', {'refresh_token': token}));
    } on OfflineException {
      rethrow;
    } on CloudException catch (e) {
      if (e.status != null && e.status! >= 400 && e.status! < 500) {
        session = null;
        store.save(null);
        throw AuthRequiredException();
      }
      rethrow;
    }
  }

  Future<void> ensureFresh() async {
    if (session == null) throw AuthRequiredException();
    final exp = (session!['expires_at'] as num?)?.toInt() ?? 0;
    if (exp - 60 < DateTime.now().millisecondsSinceEpoch ~/ 1000) await refresh();
  }

  // ---------------------------------------------------------------- HTTP
  Future<http.Response> _send(String method, Uri uri,
      {Object? body, Map<String, String>? headers, bool auth = true, bool refresh = true}) async {
    Future<http.Response> once() async {
      final h = {'apikey': key, 'Content-Type': 'application/json', ...?headers};
      if (auth) h['Authorization'] = 'Bearer ${session?['access_token']}';
      final req = http.Request(method, uri)..headers.addAll(h);
      if (body is String) req.body = body;
      if (body is Uint8List) req.bodyBytes = body;
      try {
        return await http.Response.fromStream(await _http.send(req).timeout(timeout)).timeout(timeout);
      } on SocketException catch (e) {
        throw OfflineException('No connection to ${uri.host} (${e.message})');
      } on TimeoutException {
        throw OfflineException('No connection to ${uri.host} (timed out)');
      } on http.ClientException catch (e) {
        throw OfflineException('No connection to ${uri.host} (${e.message})');
      } on HandshakeException catch (e) {
        throw CloudException('Secure connection failed: ${e.message}', retryable: true);
      }
    }

    if (auth && refresh) await ensureFresh();
    var r = await once();
    if (auth && refresh && r.statusCode == 401) {
      await this.refresh(); // التوكن انتهى بين الفحص والطلب
      r = await once();
      if (r.statusCode == 401) throw AuthRequiredException();
    }
    return r;
  }

  http.Response _check(http.Response r) {
    if (r.statusCode < 400) return r;
    String msg;
    try {
      final b = jsonDecode(r.body) as Map<String, dynamic>;
      msg = '${b['message'] ?? b['msg'] ?? r.reasonPhrase}';
    } catch (_) {
      msg = r.body.isEmpty ? '${r.reasonPhrase}' : r.body.substring(0, r.body.length.clamp(0, 200));
    }
    throw CloudException('${r.statusCode}: $msg',
        status: r.statusCode, retryable: r.statusCode >= 500 || r.statusCode == 429);
  }

  List<Map<String, dynamic>> _rows(http.Response r) =>
      (jsonDecode(_check(r).body) as List).cast<Map<String, dynamic>>();

  // ---------------------------------------------------------------- الجداول
  /// بيرجّع الصفوف مثل ما انحفظت بالسيرفر (ممكن نسخة أحدث إذا تعديلنا كان أقدم).
  Future<List<Map<String, dynamic>>> upsert(String table, List<Map<String, dynamic>> rows, String onConflict) async =>
      _rows(await _send('POST', Uri.parse('$url/rest/v1/$table?on_conflict=$onConflict'),
          body: jsonEncode(rows), headers: {'Prefer': 'resolution=merge-duplicates,return=representation'}));

  Future<List<Map<String, dynamic>>> select(String table, Map<String, String> params) async =>
      _rows(await _send('GET', Uri.parse('$url/rest/v1/$table').replace(queryParameters: params)));

  Future<List<Map<String, dynamic>>> patch(String table, Map<String, String> filters, Map<String, dynamic> body) async =>
      _rows(await _send('PATCH', Uri.parse('$url/rest/v1/$table').replace(queryParameters: filters),
          body: jsonEncode(body), headers: {'Prefer': 'return=representation'}));

  // ---------------------------------------------------------------- الصور
  /// "uploaded" أو "exists" (نفس الملف موجود: الاسم هو بصمة المحتوى).
  Future<String> upload(String bucket, String name, Uint8List data, String contentType) async {
    final r = await _send('POST', Uri.parse('$url/storage/v1/object/$bucket/${Uri.encodeFull(name)}'),
        body: data,
        headers: {'Content-Type': contentType, 'x-upsert': 'false', 'cache-control': 'max-age=31536000'});
    if (r.statusCode < 300) return 'uploaded';
    final text = r.body.toLowerCase();
    if (r.statusCode == 409 || text.contains('duplicate') || text.contains('already exists')) return 'exists';
    _check(r);
    return 'uploaded';
  }

  Future<Uint8List> download(String bucket, String name) async =>
      _check(await _send('GET', Uri.parse('$url/storage/v1/object/authenticated/$bucket/${Uri.encodeFull(name)}')))
          .bodyBytes;
}
