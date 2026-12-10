import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;

  ApiException(this.statusCode, this.message);

  @override
  String toString() => message;
}

/// REST Client สำหรับคุยกับ TraceFlow PC Server (รองรับทั้ง HTTP และ Self-signed HTTPS ในวง LAN)
class TraceFlowApiClient {
  String baseUrl;
  late final http.Client _client;

  TraceFlowApiClient(String url) : baseUrl = _normalizeUrl(url) {
    final ioHttp = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      // ยอมรับใบรับรอง Self-signed ในวง LAN โรงงานเพื่อไม่ต้องติดหน้าเตือน SSL
      ..badCertificateCallback = (X509Certificate cert, String host, int port) => true;
    _client = IOClient(ioHttp);
  }

  static String _normalizeUrl(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return 'https://10.0.164.2:8000';
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'https://$u';
    }
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  /// สลับ http:// <-> https:// อัตโนมัติกรณีเซิร์ฟเวอร์เปิดโหมด --https หรือ HTTP ปกติ
  String? alternateSchemeUrl() {
    if (baseUrl.startsWith('https://')) {
      return 'http://${baseUrl.substring(8)}';
    }
    if (baseUrl.startsWith('http://')) {
      return 'https://${baseUrl.substring(7)}';
    }
    return null;
  }

  void updateBaseUrl(String raw) {
    baseUrl = _normalizeUrl(raw);
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    return Uri.parse('$baseUrl$path').replace(queryParameters: query);
  }

  Map<String, dynamic> _decodeJson(http.Response res) {
    final body = utf8.decode(res.bodyBytes);
    dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      decoded = {'detail': body.isNotEmpty ? body : 'HTTP ${res.statusCode}'};
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final msg = decoded is Map && decoded['detail'] != null
          ? decoded['detail'].toString()
          : 'HTTP ${res.statusCode}';
      throw ApiException(res.statusCode, msg);
    }
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> getState() async {
    final res = await _client.get(_uri('/api/state')).timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> getSearchStatus() async {
    final res = await _client.get(_uri('/api/search/status')).timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> login({
    String username = '',
    String password = '',
    bool mockMode = false,
  }) async {
    final res = await _client
        .post(
          _uri('/api/auth/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'username': username,
            'password': password,
            'mock_mode': mockMode,
          }),
        )
        .timeout(const Duration(seconds: 40));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> scan(String value) async {
    final res = await _client
        .post(
          _uri('/api/batch/scan'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'value': value}),
        )
        .timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  /// สแกนและค้นหาแบบเรียลไทม์ (คืนผล PASS/FAIL/Model/Tracking/Process ทันที และสั่งเปิดหน้าเว็บ MES บนคอมได้)
  Future<Map<String, dynamic>> realtimeScan({
    required String value,
    String field = 'serial',
    bool saveToBatch = false,
    bool forceLive = false,
    bool headlessSearch = true,
    bool openWeb = false,
  }) async {
    final res = await _client
        .post(
          _uri('/api/scan/realtime'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'value': value,
            'field': field,
            'save_to_batch': saveToBatch,
            'force_live': forceLive || openWeb,
            'headless_search': openWeb ? false : headlessSearch,
            'open_web': openWeb,
          }),
        )
        .timeout(const Duration(seconds: 60));
    return _decodeJson(res);
  }

  /// สั่งเปิดหน้าเว็บ MES บน Chrome จอคอมสำหรับ Serial ที่เลือกทันที
  Future<Map<String, dynamic>> openWebForSerial({
    required String value,
    String field = 'serial',
  }) async {
    final res = await _client
        .post(
          _uri('/api/realtime/open-web'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'value': value,
            'field': field,
            'open_web': true,
          }),
        )
        .timeout(const Duration(seconds: 60));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> undoScan() async {
    final res = await _client.post(_uri('/api/batch/undo')).timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> clearBatch() async {
    final res = await _client.post(_uri('/api/batch/clear')).timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> pasteBatch(String text) async {
    final res = await _client
        .post(
          _uri('/api/batch/paste'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'text': text}),
        )
        .timeout(const Duration(seconds: 12));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> uploadTxt(String filename, Uint8List bytes) async {
    final req = http.MultipartRequest('POST', _uri('/api/batch/upload'))
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    final streamed = await _client.send(req).timeout(const Duration(seconds: 15));
    final res = await http.Response.fromStream(streamed);
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> startSearch({
    required String field,
    required String researchMode,
    required bool headlessSearch,
  }) async {
    final res = await _client
        .post(
          _uri('/api/search/start'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'field': field,
            'research_mode': researchMode,
            'headless_search': headlessSearch,
          }),
        )
        .timeout(const Duration(seconds: 12));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> stopSearch() async {
    final res = await _client.post(_uri('/api/search/stop')).timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> getResults({String scope = 'batch'}) async {
    final res = await _client
        .get(_uri('/api/results', {'scope': scope}))
        .timeout(const Duration(seconds: 15));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> updateSettings(Map<String, dynamic> payload) async {
    final res = await _client
        .put(
          _uri('/api/settings'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 10));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> clearDb({bool backup = true}) async {
    final res = await _client
        .post(
          _uri('/api/db/clear'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'backup': backup}),
        )
        .timeout(const Duration(seconds: 20));
    return _decodeJson(res);
  }

  Future<({Uint8List bytes, String filename})> downloadExport({
    required String kind, // excel | csv | serials
    required String scope,
    String process = '',
  }) async {
    final query = <String, String>{'scope': scope};
    if (kind == 'excel' && process.isNotEmpty) {
      query['process'] = process;
    }
    final res = await _client
        .get(_uri('/api/export/$kind', query))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      _decodeJson(res);
    }
    final cd = res.headers['content-disposition'] ?? '';
    final match = RegExp(r'filename="?([^";]+)"?').firstMatch(cd);
    final ext = kind == 'excel' ? 'xlsx' : (kind == 'csv' ? 'csv' : 'txt');
    final filename = match?.group(1) ?? 'traceflow_${DateTime.now().millisecondsSinceEpoch}.$ext';
    return (bytes: res.bodyBytes, filename: filename);
  }

  // ---- Auto SIIX (4 โหมด) API -------------------------------------

  Future<Map<String, dynamic>> getAutoState() async {
    final res = await _client.get(_uri('/api/auto/state')).timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> startAutoTraceRecord({
    required String tracking,
    required String judge,
    required bool verify,
    List<String>? serials,
  }) async {
    final res = await _client
        .post(
          _uri('/api/auto/trace-record'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            if (serials != null && serials.isNotEmpty) 'serials': serials,
            'tracking': tracking,
            'judge': judge,
            'verify': verify,
          }),
        )
        .timeout(const Duration(seconds: 12));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> startAutoRework({
    required String errorMsg,
    required String position,
    required String defect,
    required String action,
    List<String>? serials,
  }) async {
    final res = await _client
        .post(
          _uri('/api/auto/rework'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            if (serials != null && serials.isNotEmpty) 'serials': serials,
            'error_msg': errorMsg,
            'position': position,
            'defect': defect,
            'action': action,
          }),
        )
        .timeout(const Duration(seconds: 12));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> startAutoCancelSn({
    required String startProcess,
    required String cancelMode,
    required bool tryNext,
    required bool stopAfterOne,
    List<String>? serials,
  }) async {
    final res = await _client
        .post(
          _uri('/api/auto/cancel-sn'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            if (serials != null && serials.isNotEmpty) 'serials': serials,
            'start_process': startProcess,
            'cancel_mode': cancelMode,
            'try_next': tryNext,
            'stop_after_one': stopAfterOne,
          }),
        )
        .timeout(const Duration(seconds: 12));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> startAutoAnalysis({List<String>? serials}) async {
    final res = await _client
        .post(
          _uri('/api/auto/analysis'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            if (serials != null && serials.isNotEmpty) 'serials': serials,
          }),
        )
        .timeout(const Duration(seconds: 12));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> stopAuto() async {
    final res = await _client.post(_uri('/api/auto/stop')).timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  Future<Map<String, dynamic>> emergencyStopAuto() async {
    final res = await _client
        .post(_uri('/api/auto/emergency-stop'))
        .timeout(const Duration(seconds: 8));
    return _decodeJson(res);
  }

  Future<Uint8List> downloadAutoFile(String filename) async {
    final encoded = Uri.encodeComponent(filename);
    final res = await _client
        .get(_uri('/api/auto/file/$encoded'))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      _decodeJson(res);
    }
    return res.bodyBytes;
  }

  void dispose() {
    _client.close();
  }
}
