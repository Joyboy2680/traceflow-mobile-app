import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_client.dart';
import '../services/feedback_service.dart';
import '../widgets/auto_siix_tab.dart';
import '../widgets/history_sheet.dart';
import '../widgets/scanner_sheet.dart';

class HomeScreen extends StatefulWidget {
  final bool darkMode;
  final VoidCallback onToggleTheme;

  const HomeScreen({
    super.key,
    required this.darkMode,
    required this.onToggleTheme,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _prefServerUrl = 'tf_server_url';
  static const _prefSound = 'tf_sound_enabled';
  static const _prefScanMode = 'tf_scan_mode';

  int _tabIndex = 0;
  bool _connected = false;
  bool _loading = false;
  String? _connectionError;
  bool _soundEnabled = true;
  bool _autoRunning = false;
  final GlobalKey<AutoSiixTabState> _autoTabKey = GlobalKey<AutoSiixTabState>();

  late TraceFlowApiClient _api;
  Map<String, dynamic>? _snapshot;
  Map<String, dynamic>? _results;
  Timer? _pollTimer;

  // Scan / Input state (รองรับทั้งโหมด สแกน & ค้นหาสด และ สแกน & เก็บไว้)
  final _scanCtrl = TextEditingController();
  String _lastScannedSerial = '';
  MobileScanMode _scanMode = MobileScanMode.realtime;
  bool _rtSaveToBatch = false;
  bool _rtForceLive = false;
  bool _rtOpenWeb = true;
  bool _rtSearching = false;
  Map<String, dynamic>? _rtLatest;
  final List<Map<String, dynamic>> _rtHistory = [];

  // Run state
  String _selectedField = 'serial';
  String _researchMode = 'new';
  bool _headlessSearch = false;

  // Results state
  String _exportScope = 'batch';
  String _exportProcess = '';
  String _resultFilter = 'all';
  String _resultQuery = '';

  // Settings / Login controllers (เซตค่าเริ่มต้นพร้อมใช้งานให้ครบ)
  final _serverUrlCtrl = TextEditingController(text: 'https://10.0.164.2:8000');
  final _loginUserCtrl = TextEditingController();
  final _loginPassCtrl = TextEditingController();
  final _cfgUrlCtrl = TextEditingController(text: 'http://10.0.210.9/traceability/trace#1');
  final _cfgWbsCtrl = TextEditingController();
  final _cfgDaysCtrl = TextEditingController(text: '180');
  final _cfgDelayCtrl = TextEditingController(text: '0.5');
  final _cfgRetriesCtrl = TextEditingController(text: '2');
  final _cfgTimeoutCtrl = TextEditingController(text: '30');
  final _cfgTraysCtrl = TextEditingController(text: 'PCB=24, Radome=18');

  @override
  void initState() {
    super.initState();
    _api = TraceFlowApiClient(_serverUrlCtrl.text);
    _initPrefs();
  }

  Future<void> _initPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = prefs.getString(_prefServerUrl) ?? 'https://10.0.164.2:8000';
    final savedSound = prefs.getBool(_prefSound) ?? true;
    final savedMode = prefs.getString(_prefScanMode) ?? 'realtime';
    setState(() {
      _serverUrlCtrl.text = savedUrl;
      _soundEnabled = savedSound;
      _scanMode = savedMode == 'save' ? MobileScanMode.save : MobileScanMode.realtime;
      _api.updateBaseUrl(savedUrl);
    });
    await _refreshState();
  }

  Future<void> _setScanMode(MobileScanMode mode) async {
    if (_scanMode == mode) return;
    setState(() => _scanMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefScanMode, mode == MobileScanMode.save ? 'save' : 'realtime');
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _api.dispose();
    _scanCtrl.dispose();
    _serverUrlCtrl.dispose();
    _loginUserCtrl.dispose();
    _loginPassCtrl.dispose();
    _cfgUrlCtrl.dispose();
    _cfgWbsCtrl.dispose();
    _cfgDaysCtrl.dispose();
    _cfgDelayCtrl.dispose();
    _cfgRetriesCtrl.dispose();
    _cfgTimeoutCtrl.dispose();
    _cfgTraysCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool isError = false, bool isSuccess = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontWeight: FontWeight.w600)),
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError
            ? const Color(0xFFB91C1C)
            : isSuccess
                ? const Color(0xFF15803D)
                : const Color(0xFF0F2B4C),
        duration: const Duration(milliseconds: 2400),
      ),
    );
  }

  Future<void> _toggleSound() async {
    final next = !_soundEnabled;
    setState(() => _soundEnabled = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefSound, next);
    if (next) {
      await FeedbackService.ok(sound: true);
    }
    _toast(next ? 'เปิดเสียงและสั่นสแกนแล้ว' : 'ปิดเสียงสแกนแล้ว (ยังสั่นเตือน)');
  }

  Future<void> _saveServerUrl(String url) async {
    _api.updateBaseUrl(url);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefServerUrl, _api.baseUrl);
    _serverUrlCtrl.text = _api.baseUrl;
    await _refreshState(showToast: true);
  }

  Future<void> _refreshState({bool showToast = false}) async {
    setState(() => _loading = true);
    try {
      final snap = await _api.getState();
      _applySnapshot(snap);
      setState(() {
        _connected = true;
        _connectionError = null;
      });
      if (showToast) {
        _toast('เชื่อมต่อ PC Server สำเร็จ (${_api.baseUrl})', isSuccess: true);
      }
    } catch (e) {
      // ลองสลับ http:// <-> https:// อัตโนมัติ (แก้กรณีรัน --https หรือ HTTP ปกติให้เชื่อมติดเอง)
      final altUrl = _api.alternateSchemeUrl();
      if (altUrl != null) {
        final origUrl = _api.baseUrl;
        try {
          _api.updateBaseUrl(altUrl);
          final snap = await _api.getState();
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_prefServerUrl, _api.baseUrl);
          if (mounted) {
            _serverUrlCtrl.text = _api.baseUrl;
            _applySnapshot(snap);
            setState(() {
              _connected = true;
              _connectionError = null;
            });
            if (showToast) {
              _toast('เชื่อมต่ออัตโนมัติสำเร็จ (${_api.baseUrl})', isSuccess: true);
            }
          }
          return;
        } catch (_) {
          _api.updateBaseUrl(origUrl);
        }
      }
      if (!mounted) return;
      setState(() {
        _connected = false;
        _connectionError = e.toString();
      });
      if (showToast) {
        _toast('เชื่อมต่อไม่ได้: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applySnapshot(Map<String, dynamic> snap) {
    final settings = (snap['settings'] as Map<String, dynamic>? ?? {});
    final auth = (snap['auth'] as Map<String, dynamic>? ?? {});
    final job = (snap['job'] as Map<String, dynamic>? ?? {});
    final running = job['running'] == true;

    final sizes = (settings['tray_sizes'] as Map<String, dynamic>? ?? {'PCB': 24, 'Radome': 18});

    setState(() {
      _snapshot = snap;
      _selectedField = settings['search_field']?.toString() ?? _selectedField;
      _researchMode = settings['research_mode']?.toString() ?? _researchMode;
      _headlessSearch = settings['headless_search'] == true;

      if (_loginUserCtrl.text.isEmpty && (auth['username'] ?? '').toString().isNotEmpty) {
        _loginUserCtrl.text = auth['username'].toString();
      }
      _cfgUrlCtrl.text = (settings['trace_url'] ?? '').toString();
      _cfgWbsCtrl.text = ((settings['wbs_filter'] as List?) ?? []).join(', ');
      _cfgDaysCtrl.text = (settings['days_back'] ?? 180).toString();
      _cfgDelayCtrl.text = (settings['delay_seconds'] ?? 0.5).toString();
      _cfgRetriesCtrl.text = (settings['max_retries'] ?? 2).toString();
      _cfgTimeoutCtrl.text = (settings['timeout_seconds'] ?? 30).toString();
      _cfgTraysCtrl.text = sizes.entries.map((e) => '${e.key}=${e.value}').join(', ');
    });

    if (running && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(milliseconds: 900), (_) async {
        try {
          final latest = await _api.getSearchStatus();
          if (mounted) _applySnapshot(latest);
        } catch (_) {}
      });
    } else if (!running && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
      _loadResults();
    }
  }

  Future<void> _loadResults() async {
    if (!_connected) return;
    try {
      final res = await _api.getResults(scope: _exportScope);
      if (mounted) setState(() => _results = res);
    } catch (e) {
      _toast('โหลดผลลัพธ์ไม่ได้: $e', isError: true);
    }
  }

  // ---- Scan Actions -------------------------------------------------

  int _currentTraySize() {
    final settings = (_snapshot?['settings'] as Map<String, dynamic>? ?? {});
    final trayName = settings['tray']?.toString() ?? 'PCB';
    final sizes = (settings['tray_sizes'] as Map<String, dynamic>? ?? {'PCB': 24, 'Radome': 18});
    return (sizes[trayName] as num?)?.toInt() ?? 24;
  }

  Future<ScanFeedbackResult> _submitScan(String rawValue) async {
    final val = rawValue.trim();
    if (val.isEmpty) {
      return const ScanFeedbackResult(
        ok: false,
        trayFull: false,
        badge: 'ค่าว่าง',
        code: '',
        nextSlotText: '-',
        totalCount: 0,
      );
    }
    try {
      final res = await _api.scan(val);
      final tray = (res['tray'] as num).toInt();
      final slot = (res['slot'] as num).toInt();
      final nextTray = (res['next_tray'] as num).toInt();
      final nextSlot = (res['next_slot'] as num).toInt();
      final count = (res['count'] as num).toInt();
      final traySize = _currentTraySize();
      final trayFull = slot == traySize;

      setState(() => _lastScannedSerial = val);
      if (trayFull) {
        await FeedbackService.trayFull(sound: _soundEnabled);
      } else {
        await FeedbackService.ok(sound: _soundEnabled);
      }

      // อัปเดตสถานะในพื้นหลังโดยไม่หน่วงจังหวะสแกนกล้องตัวถัดไป
      unawaited(_refreshState());
      return ScanFeedbackResult(
        ok: true,
        trayFull: trayFull,
        badge: trayFull
            ? 'ครบถาด TRAY $tray แล้ว! ($slot/$traySize)'
            : 'บันทึก TRAY $tray · ตัวที่ $slot',
        code: val,
        nextSlotText: 'TRAY $nextTray · ตัวที่ $nextSlot',
        totalCount: count,
      );
    } catch (e) {
      await FeedbackService.error(sound: _soundEnabled);
      return ScanFeedbackResult(
        ok: false,
        trayFull: false,
        badge: e.toString(),
        code: val,
        nextSlotText: '-',
        totalCount: (_snapshot?['batch']?['count'] as num?)?.toInt() ?? 0,
      );
    }
  }

  Future<ScanFeedbackResult> _submitRealtimeScan(String rawValue) async {
    final val = rawValue.trim();
    if (val.isEmpty) {
      return const ScanFeedbackResult(
        ok: false,
        trayFull: false,
        badge: 'ค่าว่าง',
        code: '',
        nextSlotText: '-',
        totalCount: -1,
        verdict: 'ERROR',
      );
    }
    if (mounted) setState(() => _rtSearching = true);
    try {
      final res = await _api.realtimeScan(
        value: val,
        field: _selectedField,
        saveToBatch: _rtSaveToBatch,
        forceLive: _rtForceLive || _rtOpenWeb,
        headlessSearch: _rtOpenWeb ? false : _headlessSearch,
        openWeb: _rtOpenWeb,
      );
      final found = res['found'] == true;
      final verdict = (res['verdict'] ?? (found ? 'PASS' : 'NOT_FOUND')).toString();
      final model = (res['model'] ?? '').toString();
      final tracking = (res['tracking'] ?? '').toString();
      final latestProc = (res['latest_process'] ?? '').toString();
      final procCount = (res['process_count'] as num?)?.toInt() ?? 0;
      final failCount = (res['fail_count'] as num?)?.toInt() ?? 0;
      final elapsedMs = (res['elapsed_ms'] as num?)?.toInt() ?? 0;
      final source = (res['source'] ?? 'live').toString();
      final batchCount = (res['batch_count'] as num?)?.toInt() ?? -1;
      final savedToBatch = res['saved_to_batch'] == true;
      final note = (res['note'] ?? '').toString();

      final now = DateTime.now();
      final hhmmss =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
      final enriched = <String, dynamic>{
        ...res,
        'scanned_at': hhmmss,
      };

      if (mounted) {
        setState(() {
          _rtLatest = enriched;
          _rtHistory.removeWhere((e) => e['value']?.toString() == val);
          _rtHistory.insert(0, enriched);
          if (_rtHistory.length > 60) {
            _rtHistory.removeRange(60, _rtHistory.length);
          }
          if (savedToBatch) {
            _lastScannedSerial = val;
          }
        });
      }

      if (found && verdict == 'PASS') {
        await FeedbackService.ok(sound: _soundEnabled);
      } else {
        await FeedbackService.error(sound: _soundEnabled);
      }

      if (savedToBatch || source == 'live' || source == 'mock') {
        unawaited(_refreshState());
      }

      final srcLabel = source == 'cache'
          ? '⚡ ${elapsedMs}ms · จาก DB'
          : (source == 'mock' ? '🧪 ${elapsedMs}ms · Mock' : '🌐 ${elapsedMs}ms · ค้นสด');
      final badge = !found
          ? 'ไม่พบข้อมูล'
          : (verdict == 'FAIL'
              ? 'FAIL (สะสม $failCount ครั้ง)'
              : (failCount > 0 ? 'PASS (เคย Fail $failCount)' : 'PASS ✓'));
      final subtitle = !found
          ? (note.isNotEmpty ? note : 'ไม่พบในระบบในช่วงวันที่ที่กำหนด')
          : [
              if (model.isNotEmpty) 'Model: $model',
              if (tracking.isNotEmpty) 'Trk: $tracking',
            ].join('  ·  ');
      final detail = !found
          ? (savedToBatch ? '💾 บันทึกเข้าชุดแล้ว' : '')
          : [
              if (latestProc.isNotEmpty) 'ล่าสุด: $latestProc',
              '$procCount Process',
              if (savedToBatch) '💾 เก็บเข้าชุดแล้ว',
            ].join('  ·  ');

      return ScanFeedbackResult(
        ok: found && verdict == 'PASS',
        trayFull: false,
        badge: badge,
        code: val,
        nextSlotText: '-',
        totalCount: batchCount,
        verdict: verdict,
        subtitle: subtitle,
        detailLine: detail,
        sourceTag: srcLabel,
      );
    } catch (e) {
      await FeedbackService.error(sound: _soundEnabled);
      var msg = e.toString();
      if (e is ApiException && e.statusCode == 404) {
        msg = 'กรุณาอัปเดต TraceFlow Collector บนคอมเป็น v2.4.0 เพื่อใช้โหมดค้นหาสด';
      }
      return ScanFeedbackResult(
        ok: false,
        trayFull: false,
        badge: 'ค้นหาไม่สำเร็จ',
        code: val,
        nextSlotText: '-',
        totalCount: -1,
        verdict: 'ERROR',
        subtitle: msg,
        detailLine: '',
        sourceTag: '⚠ Error',
      );
    } finally {
      if (mounted) setState(() => _rtSearching = false);
    }
  }

  Future<ScanFeedbackResult> _handleScannerCode(String rawValue, MobileScanMode mode) {
    if (mode == MobileScanMode.realtime) {
      return _submitRealtimeScan(rawValue);
    }
    return _submitScan(rawValue);
  }

  Future<void> _openNativeScanner() async {
    if (!_connected) {
      _toast('กรุณาเชื่อมต่อ PC Server ในแท็บตั้งค่าก่อน', isError: true);
      setState(() => _tabIndex = 4);
      return;
    }
    final batch = (_snapshot?['batch'] as Map<String, dynamic>? ?? {});
    final nextTray = batch['next_tray'] ?? 1;
    final nextSlot = batch['next_slot'] ?? 1;
    final count = (batch['count'] as num?)?.toInt() ?? 0;

    await Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => NativeScannerScreen(
          onScanCode: _handleScannerCode,
          initialMode: _scanMode,
          onModeChanged: (m) => _setScanMode(m),
          initialNextSlot: 'TRAY $nextTray · ตัวที่ $nextSlot',
          initialCount: count,
          soundEnabled: _soundEnabled,
          onToggleSound: _toggleSound,
        ),
      ),
    );
    await _refreshState();
  }

  Future<void> _openPasteDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('วางรายการ Serial (บรรทัดละ 1 ตัว)'),
        content: TextField(
          controller: ctrl,
          maxLines: 8,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          decoration: const InputDecoration(
            hintText: 'วางเลขจาก LINE / Excel / Notes ที่นี่...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('ยกเลิก')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('นำเข้ารายการ')),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      try {
        final res = await _api.pasteBatch(ctrl.text);
        _toast('นำเข้า ${res['count']} เลข (ตัดซ้ำ ${res['duplicates']})', isSuccess: true);
        await _refreshState();
      } catch (e) {
        _toast(e.toString(), isError: true);
      }
    }
  }

  Future<void> _pickAndUploadTxt() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['txt'],
      );
      if (files.isEmpty) return;
      final f = files.first;
      final bytes = await f.readAsBytes();
      final res = await _api.uploadTxt(f.name, bytes);
      _toast('อัปโหลด ${res['count']} เลขเรียบร้อย', isSuccess: true);
      await _refreshState();
    } catch (e) {
      _toast('อัปโหลดไม่สำเร็จ: $e', isError: true);
    }
  }

  Future<void> _downloadAndShare(String kind) async {
    _toast('กำลังสร้างไฟล์รายงาน...');
    try {
      final res = await _api.downloadExport(
        kind: kind,
        scope: _exportScope,
        process: _exportProcess,
      );
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/${res.filename}');
      await file.writeAsBytes(res.bytes, flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'รายงาน TraceFlow Collector (${res.filename})',
        ),
      );
    } catch (e) {
      _toast('ส่งออกไม่สำเร็จ: $e', isError: true);
    }
  }

  // ---- Build UI -----------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final auth = (_snapshot?['auth'] as Map<String, dynamic>? ?? {});
    final job = (_snapshot?['job'] as Map<String, dynamic>? ?? {});
    final isRunning = job['running'] == true;
    final isMock = auth['mode'] == 'mock';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 14,
        title: Row(
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0EA5E9).withValues(alpha: 0.22),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/logo.png',
                  width: 38,
                  height: 38,
                  fit: BoxFit.cover,
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Flexible(
                        child: Text(
                          'TraceFlow Mobile',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0F2FE),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'v2.5.1',
                          style: TextStyle(
                            color: Color(0xFF0369A1),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 1),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _connected ? const Color(0xFF10B981) : const Color(0xFFEF4444),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          _connected ? _api.baseUrl : 'ยังไม่เชื่อมต่อ PC Server',
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _connected ? const Color(0xFF059669) : const Color(0xFFDC2626),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          if (_connected)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: isMock ? const Color(0xFFFEF3C7) : const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                isMock ? 'Mock' : (auth['logged_in'] == true ? auth['username'].toString() : 'Chrome'),
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: isMock ? const Color(0xFFB45309) : const Color(0xFF15803D),
                ),
              ),
            ),
          IconButton(
            onPressed: _toggleSound,
            tooltip: 'เสียงสแกน',
            icon: Icon(
              _soundEnabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
            ),
          ),
          IconButton(
            onPressed: widget.onToggleTheme,
            tooltip: 'สลับโหมดสี',
            icon: Icon(widget.darkMode ? Icons.light_mode_rounded : Icons.dark_mode_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_connected)
            Material(
              color: const Color(0xFFFEF3C7),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                child: Row(
                  children: [
                    const Icon(Icons.wifi_off_rounded, color: Color(0xFFB45309), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'ยังเชื่อม PC Server ไม่ได้ (${_api.baseUrl})',
                        style: const TextStyle(
                          color: Color(0xFF92400E),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _tabIndex = 4),
                      child: const Text('ตั้งค่า IP'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _tabIndex,
              children: [
                _buildScanTab(context),
                _buildRunTab(context),
                AutoSiixTab(
                  key: _autoTabKey,
                  api: _api,
                  connected: _connected,
                  batchCount: (_snapshot?['batch']?['count'] as num?)?.toInt() ?? 0,
                  soundEnabled: _soundEnabled,
                  onToggleSound: () => setState(() => _soundEnabled = !_soundEnabled),
                  onToast: _toast,
                  onRunningChanged: (running) {
                    if (mounted && _autoRunning != running) {
                      setState(() => _autoRunning = running);
                    }
                  },
                ),
                _buildResultsTab(context),
                _buildSettingsTab(context),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) {
          setState(() => _tabIndex = idx);
          if (idx == 2) _autoTabKey.currentState?.refresh();
          if (idx == 3) _loadResults();
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.qr_code_scanner_rounded),
            label: 'สแกน',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: isRunning,
              backgroundColor: const Color(0xFF16A34A),
              child: const Icon(Icons.play_circle_outline_rounded),
            ),
            selectedIcon: const Icon(Icons.play_circle_rounded),
            label: 'ค้นหา',
          ),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: _autoRunning || _snapshot?['auto_running'] == true,
              backgroundColor: const Color(0xFF16A34A),
              child: const Icon(Icons.bolt_outlined),
            ),
            selectedIcon: const Icon(Icons.bolt_rounded),
            label: 'Auto',
          ),
          const NavigationDestination(
            icon: Icon(Icons.bar_chart_rounded),
            label: 'ผลลัพธ์',
          ),
          const NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'ตั้งค่า',
          ),
        ],
      ),
    );
  }

  // ---- TAB 1: SCAN (2 โหมด: สแกน & ค้นหาสด / สแกน & เก็บไว้) -------

  void _openHistoryForRealtime(Map<String, dynamic> rt) {
    final item = rt['item'] as Map<String, dynamic>?;
    if (item == null) {
      _toast('ไม่มีประวัติ Process สำหรับรายการนี้');
      return;
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => HistoryBottomSheet(item: item),
    );
  }

  Widget _buildScanModeSwitcher(BuildContext context, int batchCount) {
    final theme = Theme.of(context);
    final isRt = _scanMode == MobileScanMode.realtime;
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => _setScanMode(MobileScanMode.realtime),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: isRt
                      ? const LinearGradient(colors: [Color(0xFF059669), Color(0xFF10B981)])
                      : null,
                  boxShadow: isRt
                      ? [
                          BoxShadow(
                            color: const Color(0xFF10B981).withValues(alpha: 0.28),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.bolt_rounded,
                      size: 18,
                      color: isRt ? Colors.white : theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        'สแกน & ค้นหาสด',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: isRt ? Colors.white : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: GestureDetector(
              onTap: () => _setScanMode(MobileScanMode.save),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: !isRt
                      ? const LinearGradient(colors: [Color(0xFF0284C7), Color(0xFF0EA5E9)])
                      : null,
                  boxShadow: !isRt
                      ? [
                          BoxShadow(
                            color: const Color(0xFF0284C7).withValues(alpha: 0.28),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.inventory_2_rounded,
                      size: 17,
                      color: !isRt ? Colors.white : theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        batchCount > 0 ? 'สแกน & เก็บไว้ ($batchCount)' : 'สแกน & เก็บไว้',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: !isRt ? Colors.white : theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRealtimeHeroCard(BuildContext context) {
    final rt = _rtLatest;
    if (rt == null) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF047857), Color(0xFF059669), Color(0xFF10B981)],
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF10B981).withValues(alpha: 0.28),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.asset('assets/logo.png', width: 20, height: 20, fit: BoxFit.cover),
                ),
                const SizedBox(width: 8),
                const Text(
                  'โหมดเรียลไทม์ (สแกนปุ๊บรู้ผลปั๊บ)',
                  style: TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'พร้อมสแกนค้นหาสด',
              style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'เปิดกล้องหรือยิงปืน Bluetooth — แอปจะดึง Model, Tracking, Process ล่าสุด และสถานะ PASS / FAIL ขึ้นมาทันที',
              style: TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.35),
            ),
          ],
        ),
      );
    }

    final found = rt['found'] == true;
    final verdict = (rt['verdict'] ?? (found ? 'PASS' : 'NOT_FOUND')).toString();
    final sn = (rt['value'] ?? '-').toString();
    final model = (rt['model'] ?? '').toString();
    final tracking = (rt['tracking'] ?? '').toString();
    final latestProc = (rt['latest_process'] ?? '').toString();
    final procCount = (rt['process_count'] as num?)?.toInt() ?? 0;
    final failCount = (rt['fail_count'] as num?)?.toInt() ?? 0;
    final elapsedMs = (rt['elapsed_ms'] as num?)?.toInt() ?? 0;
    final source = (rt['source'] ?? 'live').toString();
    final note = (rt['note'] ?? '').toString();
    final saved = rt['saved_to_batch'] == true || rt['already_in_batch'] == true;

    final List<Color> gradColors = !found
        ? const [Color(0xFFB45309), Color(0xFFD97706), Color(0xFFF59E0B)]
        : (verdict == 'FAIL'
            ? const [Color(0xFF991B1B), Color(0xFFDC2626), Color(0xFFEF4444)]
            : const [Color(0xFF047857), Color(0xFF059669), Color(0xFF10B981)]);

    final srcText = source == 'cache'
        ? '⚡ ${elapsedMs}ms · DB'
        : (source == 'mock' ? '🧪 ${elapsedMs}ms · Mock' : '🌐 ${elapsedMs}ms · สด');

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradColors,
        ),
        boxShadow: [
          BoxShadow(
            color: gradColors[1].withValues(alpha: 0.30),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: Colors.white38),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      !found
                          ? Icons.help_outline_rounded
                          : (verdict == 'FAIL' ? Icons.cancel_rounded : Icons.check_circle_rounded),
                      color: Colors.white,
                      size: 16,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      !found
                          ? 'ไม่พบข้อมูล'
                          : (verdict == 'FAIL'
                              ? 'FAIL (สะสม $failCount ครั้ง)'
                              : (failCount > 0 ? 'PASS (เคย Fail $failCount)' : 'PASS')),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                srcText,
                style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            sn,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'monospace',
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          if (!found)
            Text(
              note.isNotEmpty ? note : 'ไม่พบข้อมูลในระบบในช่วงวันที่ที่กำหนด',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            )
          else ...[
            Text(
              'Model: ${model.isNotEmpty ? model : "-"}  ·  Tracking: ${tracking.isNotEmpty ? tracking : "-"}',
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 3),
            Text(
              'Process ล่าสุด: ${latestProc.isNotEmpty ? latestProc : "-"}  ·  ทั้งหมด $procCount Process',
              style: const TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (found && rt['item'] != null)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: gradColors[0],
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () => _openHistoryForRealtime(rt),
                  icon: const Icon(Icons.history_rounded, size: 17),
                  label: const Text('ดูประวัติ Process'),
                ),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.24),
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _rtSearching
                    ? null
                    : () async {
                        if (mounted) setState(() => _rtSearching = true);
                        try {
                          await _api.openWebForSerial(value: sn, field: _selectedField);
                          _toast('🌐 เปิดหน้าเว็บ MES สำหรับ $sn บนจอคอมแล้ว', isSuccess: true);
                        } catch (e) {
                          _toast('เปิดหน้าเว็บไม่สำเร็จ: $e', isError: true);
                        } finally {
                          if (mounted) setState(() => _rtSearching = false);
                        }
                      },
                icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                label: const Text('เปิดหน้าเว็บดู'),
              ),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.22),
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: saved
                    ? null
                    : () async {
                        final res = await _submitScan(sn);
                        _toast(res.badge, isSuccess: res.ok, isError: !res.ok);
                        if (res.ok && mounted) {
                          setState(() {
                            rt['saved_to_batch'] = true;
                          });
                        }
                      },
                icon: Icon(saved ? Icons.check_rounded : Icons.add_box_outlined, size: 17),
                label: Text(saved ? 'อยู่ในชุดแล้ว' : 'เก็บลงชุด'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildScanTab(BuildContext context) {
    final theme = Theme.of(context);
    final batch = (_snapshot?['batch'] as Map<String, dynamic>? ?? {});
    final settings = (_snapshot?['settings'] as Map<String, dynamic>? ?? {});
    final items = (batch['items'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final count = (batch['count'] as num?)?.toInt() ?? 0;
    final nextTray = batch['next_tray'] ?? 1;
    final nextSlot = batch['next_slot'] ?? 1;
    final trayName = settings['tray']?.toString() ?? 'PCB';
    final sizes = (settings['tray_sizes'] as Map<String, dynamic>? ?? {'PCB': 24, 'Radome': 18});
    final traySize = (sizes[trayName] as num?)?.toInt() ?? 24;
    final inCurrent = count == 0 ? 0 : ((count - 1) % traySize) + 1;
    final curTrayNum = count == 0 ? 1 : ((count - 1) ~/ traySize) + 1;
    final progress = (inCurrent / traySize).clamp(0.0, 1.0);
    final isRt = _scanMode == MobileScanMode.realtime;

    return RefreshIndicator(
      onRefresh: () => _refreshState(),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          // 1) สวิตช์เลือก 2 โหมดหลัก: สแกน & ค้นหาสด vs สแกน & เก็บไว้
          _buildScanModeSwitcher(context, count),
          const SizedBox(height: 12),

          if (isRt) ...[
            // ---- โหมดที่ 1: สแกน & ค้นหาเรียลไทม์ ----
            _buildRealtimeHeroCard(context),
            const SizedBox(height: 14),

            // Primary Camera CTA (Emerald Realtime Pill)
            Container(
              height: 58,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(
                  colors: [Color(0xFF059669), Color(0xFF10B981)],
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF059669).withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                ),
                onPressed: _openNativeScanner,
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 25),
                label: const Text(
                  'เปิดกล้องสแกน + ค้นหาเรียลไทม์',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Manual / Bluetooth Gun Real-Time Input + Option Chips
            Card(
              child: Padding(
                padding: const EdgeInsets.all(15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _scanCtrl,
                            style: const TextStyle(fontFamily: 'monospace'),
                            decoration: const InputDecoration(
                              hintText: 'ยิง Bluetooth Gun หรือพิมพ์ Serial เพื่อค้นหาสด...',
                              isDense: true,
                            ),
                            onSubmitted: (val) async {
                              if (val.trim().isEmpty || _rtSearching) return;
                              final res = await _submitRealtimeScan(val);
                              _scanCtrl.clear();
                              _toast(
                                '${res.code}: ${res.badge}',
                                isSuccess: res.ok,
                                isError: !res.ok,
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                          onPressed: _rtSearching
                              ? null
                              : () async {
                                  final val = _scanCtrl.text;
                                  if (val.trim().isEmpty) return;
                                  final res = await _submitRealtimeScan(val);
                                  _scanCtrl.clear();
                                  _toast(
                                    '${res.code}: ${res.badge}',
                                    isSuccess: res.ok,
                                    isError: !res.ok,
                                  );
                                },
                          child: _rtSearching
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Text('ค้นหาสด'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 11),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        FilterChip(
                          label: const Text('🌐 เปิดหน้าเว็บดูบนคอม'),
                          selected: _rtOpenWeb,
                          onSelected: (v) => setState(() => _rtOpenWeb = v),
                        ),
                        FilterChip(
                          label: const Text('💾 เก็บลงชุดไปด้วย'),
                          selected: _rtSaveToBatch,
                          onSelected: (v) => setState(() => _rtSaveToBatch = v),
                        ),
                        FilterChip(
                          label: const Text('🔄 ดึงเว็บสดทุกครั้ง'),
                          selected: _rtForceLive,
                          onSelected: (v) => setState(() => _rtForceLive = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final entry in const [
                          ('serial', 'Serial'),
                          ('panelSerial', 'Panel'),
                          ('serialAssy', 'Assy'),
                        ])
                          ChoiceChip(
                            label: Text(entry.$2),
                            selected: _selectedField == entry.$1,
                            onSelected: (_) => setState(() => _selectedField = entry.$1),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Real-Time History List
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'ประวัติสแกนค้นหาสด (${_rtHistory.length})',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                        ),
                        if (_rtHistory.isNotEmpty)
                          TextButton(
                            onPressed: () => setState(() {
                              _rtHistory.clear();
                              _rtLatest = null;
                            }),
                            child: const Text('ล้างประวัติ'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (_rtHistory.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 22),
                        child: Center(
                          child: Text('ยังไม่มีประวัติ — สแกนเพื่อดูผล PASS / FAIL แบบเรียลไทม์ทันที'),
                        ),
                      )
                    else
                      ..._rtHistory.map((rt) {
                        final found = rt['found'] == true;
                        final verdict = (rt['verdict'] ?? (found ? 'PASS' : 'NOT_FOUND')).toString();
                        final sn = (rt['value'] ?? '-').toString();
                        final model = (rt['model'] ?? '').toString();
                        final latestProc = (rt['latest_process'] ?? '').toString();
                        final scannedAt = (rt['scanned_at'] ?? '').toString();
                        final badgeBg = !found
                            ? const Color(0xFFFEF3C7)
                            : (verdict == 'FAIL' ? const Color(0xFFFEE2E2) : const Color(0xFFDCFCE7));
                        final badgeFg = !found
                            ? const Color(0xFFB45309)
                            : (verdict == 'FAIL' ? const Color(0xFFB91C1C) : const Color(0xFF15803D));
                        return InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            setState(() => _rtLatest = rt);
                            if (found && rt['item'] != null) {
                              _openHistoryForRealtime(rt);
                            }
                          },
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 7),
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerLowest,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: badgeBg,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    !found ? 'ไม่พบ' : verdict,
                                    style: TextStyle(
                                      color: badgeFg,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        sn,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontFamily: 'monospace',
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        found
                                            ? '${model.isNotEmpty ? model : "-"} · ${latestProc.isNotEmpty ? latestProc : "-"}'
                                            : (rt['note']?.toString() ?? 'ไม่พบข้อมูล'),
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                Text(scannedAt, style: theme.textTheme.bodySmall),
                              ],
                            ),
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ),
          ] else ...[
            // ---- โหมดที่ 2: สแกน & เก็บไว้ในชุด (นับถาดอัตโนมัติ) ----
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF0284C7), Color(0xFF0EA5E9), Color(0xFF38BDF8)],
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0EA5E9).withValues(alpha: 0.28),
                    blurRadius: 22,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.asset('assets/logo.png', width: 18, height: 18, fit: BoxFit.cover),
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                'ตำแหน่งถัดไปในถาด (เก็บไว้ในชุด)',
                                style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'TRAY $nextTray · ตัวที่ $nextSlot',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.20),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white30),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '$count',
                              style: const TextStyle(
                                color: Colors.white,
                                fontFamily: 'monospace',
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Text('รายการ', style: TextStyle(color: Colors.white70, fontSize: 11)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'TRAY $curTrayNum: $inCurrent / $traySize ตัว ($trayName)',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      Text(
                        '${(progress * 100).round()}%',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 7,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                  if (count > 0) ...[
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: const Color(0xFF0284C7),
                          ),
                          onPressed: () {
                            setState(() => _tabIndex = 2);
                            _autoTabKey.currentState?.refresh();
                          },
                          icon: const Icon(Icons.bolt_rounded, size: 17),
                          label: const Text('ไป Auto'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white.withValues(alpha: 0.22),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () => setState(() => _tabIndex = 1),
                          icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                          label: Text('ค้นหา $count ตัว'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 14),

            // Primary Native Camera Scanner CTA (Elevated Sky Pill)
            Container(
              height: 58,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                gradient: const LinearGradient(
                  colors: [Color(0xFF0284C7), Color(0xFF0EA5E9)],
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0284C7).withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                ),
                onPressed: _openNativeScanner,
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 25),
                label: const Text(
                  'เปิดกล้องสแกนเก็บเข้าชุด (เสียง + สั่น)',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Manual / Bluetooth Input Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(15),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _scanCtrl,
                            style: const TextStyle(fontFamily: 'monospace'),
                            decoration: const InputDecoration(
                              hintText: 'พิมพ์หรือยิง Bluetooth Gun เพื่อเก็บไว้...',
                              isDense: true,
                            ),
                            onSubmitted: (val) async {
                              final res = await _submitScan(val);
                              if (res.ok) _scanCtrl.clear();
                              _toast(res.badge, isSuccess: res.ok, isError: !res.ok);
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            final res = await _submitScan(_scanCtrl.text);
                            if (res.ok) _scanCtrl.clear();
                            _toast(res.badge, isSuccess: res.ok, isError: !res.ok);
                          },
                          child: const Text('เก็บไว้'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Tray selector chips
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: sizes.entries.map((e) {
                        final selected = e.key == trayName;
                        return ChoiceChip(
                          label: Text('${e.key} (${e.value} ตัว/ถาด)'),
                          selected: selected,
                          onSelected: (_) async {
                            try {
                              final updated = await _api.updateSettings({'tray': e.key});
                              _applySnapshot(updated);
                            } catch (err) {
                              _toast(err.toString(), isError: true);
                            }
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    // Modern 4-Column Quick Action Tiles
                    Row(
                      children: [
                        Expanded(
                          child: _quickActionTile(
                            icon: Icons.undo_rounded,
                            label: 'Undo',
                            color: const Color(0xFF0284C7),
                            bgColor: const Color(0xFFE0F2FE),
                            onTap: () async {
                              try {
                                final res = await _api.undoScan();
                                _toast('Undo: ลบ ${res['removed']} แล้ว', isSuccess: true);
                                await _refreshState();
                              } catch (e) {
                                _toast(e.toString(), isError: true);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _quickActionTile(
                            icon: Icons.content_paste_rounded,
                            label: 'วางเลข',
                            color: const Color(0xFF0284C7),
                            bgColor: const Color(0xFFE0F2FE),
                            onTap: _openPasteDialog,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _quickActionTile(
                            icon: Icons.upload_file_rounded,
                            label: 'ไฟล์ .txt',
                            color: const Color(0xFF059669),
                            bgColor: const Color(0xFFECFDF5),
                            onTap: _pickAndUploadTxt,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _quickActionTile(
                            icon: Icons.delete_outline_rounded,
                            label: 'ชุดใหม่',
                            color: const Color(0xFFDC2626),
                            bgColor: const Color(0xFFFEF2F2),
                            onTap: () async {
                              try {
                                await _api.clearBatch();
                                setState(() => _lastScannedSerial = '');
                                _toast('เริ่มชุดใหม่แล้ว');
                                await _refreshState();
                              } catch (e) {
                                _toast(e.toString(), isError: true);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Batch List
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'รายการที่เก็บไว้ในชุดปัจจุบัน',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                        ),
                        Text('$count ตัว', style: theme.textTheme.bodySmall),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (items.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 22),
                        child: Center(
                          child: Text('ยังไม่มีรายการ — กด "เปิดกล้องสแกนเก็บเข้าชุด" เพื่อเริ่มต้น'),
                        ),
                      )
                    else
                      ...items.reversed.take(80).map((item) {
                        final sn = item['number'].toString();
                        final isLatest = sn == _lastScannedSerial;
                        final status = item['status'].toString();
                        return Container(
                          margin: const EdgeInsets.only(bottom: 7),
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                          decoration: BoxDecoration(
                            color: isLatest
                                ? const Color(0xFFDCFCE7)
                                : theme.colorScheme.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: isLatest
                                  ? const Color(0xFF15803D)
                                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.surface,
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(color: theme.colorScheme.outlineVariant),
                                ),
                                child: Text(
                                  'T${item['tray']}-${item['slot'].toString().padLeft(2, '0')}',
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  sn,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              _StatusPill(status: status),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---- TAB 2: RUN SEARCH --------------------------------------------

  Widget _buildRunTab(BuildContext context) {
    final job = (_snapshot?['job'] as Map<String, dynamic>? ?? {});
    final batchCount = (_snapshot?['batch']?['count'] as num?)?.toInt() ?? 0;
    final running = job['running'] == true;
    final total = (job['total'] as num?)?.toInt() ?? 0;
    final done = (job['done'] as num?)?.toInt() ?? 0;
    final pct = total > 0 ? done / total : 0.0;
    final logs = (job['logs'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('ตั้งค่ารอบการค้นหา', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    Text('$batchCount ตัวในชุด'),
                  ],
                ),
                const SizedBox(height: 12),
                const Text('ช่องค้นหาในระบบ MES', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'serial', label: Text('Serial')),
                    ButtonSegment(value: 'panelSerial', label: Text('Panel')),
                    ButtonSegment(value: 'serialAssy', label: Text('Assembly')),
                  ],
                  selected: {_selectedField},
                  onSelectionChanged: (s) => setState(() => _selectedField = s.first),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _researchMode,
                  decoration: const InputDecoration(
                    labelText: 'โหมดค้นซ้ำ',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'new', child: Text('เฉพาะเลขใหม่ / ไม่พบ / ผิดพลาด')),
                    DropdownMenuItem(value: 'fail', child: Text('รวมตัวที่เคย Fail (เทสซ้ำแล้ว)')),
                    DropdownMenuItem(value: 'all', child: Text('ค้นซ้ำใหม่ทั้งหมด')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _researchMode = v);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('ซ่อนหน้าต่าง Chrome บน PC (Headless)'),
                  value: _headlessSearch,
                  onChanged: (v) => setState(() => _headlessSearch = v),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF15803D),
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: running
                            ? null
                            : () async {
                                try {
                                  final res = await _api.startSearch(
                                    field: _selectedField,
                                    researchMode: _researchMode,
                                    headlessSearch: _headlessSearch,
                                  );
                                  _toast(
                                    res['started'] == true
                                        ? 'เริ่มค้นหา ${res['pending']} รายการ'
                                        : res['message'].toString(),
                                    isSuccess: true,
                                  );
                                  await _refreshState();
                                } catch (e) {
                                  _toast(e.toString(), isError: true);
                                }
                              },
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('เริ่มค้นหา'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFB91C1C),
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: !running
                            ? null
                            : () async {
                                await _api.stopSearch();
                                _toast('กำลังหยุดการค้นหา...');
                                await _refreshState();
                              },
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('หยุดค้นหา'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('สถานะการทำงานบน PC', style: TextStyle(fontWeight: FontWeight.w700)),
                    Text('${(pct * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                ),
                const SizedBox(height: 6),
                Text((job['message'] ?? 'พร้อมใช้งาน').toString()),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(value: pct, minHeight: 10),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _MiniCountTile(label: 'สำเร็จ', value: '${job['ok'] ?? 0}', color: const Color(0xFF15803D)),
                    const SizedBox(width: 8),
                    _MiniCountTile(label: 'ไม่พบ', value: '${job['not_found'] ?? 0}', color: const Color(0xFFB45309)),
                    const SizedBox(width: 8),
                    _MiniCountTile(label: 'ผิดพลาด', value: '${job['failed'] ?? 0}', color: const Color(0xFFB91C1C)),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('บันทึกการทำงานสด', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(minHeight: 140, maxHeight: 260),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B1320),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: logs.isEmpty
                      ? const Text('ยังไม่มีบันทึกการทำงาน', style: TextStyle(color: Colors.white60, fontSize: 12))
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: logs.length,
                          itemBuilder: (_, i) {
                            final l = logs[i];
                            final lvl = l['level']?.toString() ?? 'info';
                            final color = lvl == 'ok'
                                ? const Color(0xFF4ADE80)
                                : lvl == 'warn'
                                    ? const Color(0xFFFBBF24)
                                    : lvl == 'err'
                                        ? const Color(0xFFF87171)
                                        : const Color(0xFFDBE4F0);
                            return Text(
                              '[${l['time']}] ${l['message']}',
                              style: TextStyle(
                                color: color,
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                                height: 1.45,
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---- TAB 3: RESULTS & EXPORT --------------------------------------

  Widget _buildResultsTab(BuildContext context) {
    final kpis = (_results?['kpis'] ?? _snapshot?['kpis'] ?? <String, dynamic>{}) as Map<String, dynamic>;
    final serials = (_results?['serials'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final missing = (_results?['missing'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final processes = (_snapshot?['processes'] as List<dynamic>? ?? []).map((e) => e.toString()).toList();

    final serialCount = (kpis['serials'] as num?)?.toInt() ?? 0;
    final fpy = (kpis['fpy'] as num?)?.toDouble() ?? 0.0;
    final failSerials = (kpis['fail_serials'] as num?)?.toInt() ?? 0;
    final oddCount = (kpis['odd_count'] as num?)?.toInt() ?? 0;
    final missingCount = (kpis['missing_count'] as num?)?.toInt() ?? 0;

    final q = _resultQuery.trim().toLowerCase();
    final filteredSerials = serials.where((s) {
      if (_resultFilter == 'fail' && s['ever_failed'] != true) return false;
      if (_resultFilter == 'odd' && s['is_odd'] != true) return false;
      if (q.isNotEmpty) {
        final hay = '${s['serial']} ${s['model']} ${s['tracking']}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList();

    final filteredMissing = missing.where((m) {
      if (q.isEmpty) return true;
      return m['number'].toString().toLowerCase().contains(q);
    }).toList();

    return RefreshIndicator(
      onRefresh: _loadResults,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.55,
            children: [
              _KpiTile(
                label: 'Serial ที่พบ',
                value: '$serialCount',
                sub: '${kpis['models'] ?? 0} Model · ${kpis['trackings'] ?? 0} Trk',
              ),
              _KpiTile(
                label: 'First Pass Yield',
                value: serialCount > 0 ? '${(fpy * 100).toStringAsFixed(1)}%' : '-',
                sub: 'ผ่านรอบแรก ${kpis['pass_serials'] ?? 0} ตัว',
                accent: const Color(0xFF15803D),
              ),
              _KpiTile(
                label: 'เคย Fail',
                value: '$failSerials',
                sub: 'Fail สะสม ${kpis['fail_events'] ?? 0} ครั้ง',
                accent: const Color(0xFFB91C1C),
              ),
              _KpiTile(
                label: 'หลุดชุด / ไม่พบ',
                value: '${oddCount + missingCount}',
                sub: 'หลุด $oddCount · ไม่พบ $missingCount',
                accent: const Color(0xFFB45309),
              ),
            ],
          ),

          if (failSerials > 0 && ((_snapshot?['batch']?['count'] as num?)?.toInt() ?? 0) > 0) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFB91C1C),
                minimumSize: const Size.fromHeight(44),
              ),
              onPressed: () async {
                try {
                  final res = await _api.startSearch(
                    field: _selectedField,
                    researchMode: 'fail',
                    headlessSearch: _headlessSearch,
                  );
                  _toast(res['message'].toString(), isSuccess: true);
                  setState(() => _tabIndex = 1);
                  await _refreshState();
                } catch (e) {
                  _toast(e.toString(), isError: true);
                }
              },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('ค้นซ้ำเฉพาะตัวที่เคย Fail ทันที'),
            ),
          ],

          const SizedBox(height: 12),

          // Export Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('ส่งออก & แชร์รายงาน (Excel / LINE)', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _exportScope,
                          isDense: true,
                          decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'ขอบเขต'),
                          items: const [
                            DropdownMenuItem(value: 'batch', child: Text('ชุดปัจจุบัน')),
                            DropdownMenuItem(value: 'all', child: Text('ทั้งหมดใน DB')),
                            DropdownMenuItem(value: '7d', child: Text('ย้อนหลัง 7 วัน')),
                            DropdownMenuItem(value: '30d', child: Text('ย้อนหลัง 30 วัน')),
                          ],
                          onChanged: (v) {
                            if (v != null) {
                              setState(() => _exportScope = v);
                              _loadResults();
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: processes.contains(_exportProcess) ? _exportProcess : '',
                          isDense: true,
                          decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Process'),
                          items: [
                            const DropdownMenuItem(value: '', child: Text('ทุก PROCESS')),
                            ...processes.map((p) => DropdownMenuItem(value: p, child: Text(p))),
                          ],
                          onChanged: (v) => setState(() => _exportProcess = v ?? ''),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: () => _downloadAndShare('excel'),
                          icon: const Icon(Icons.table_view_rounded, size: 18),
                          label: const Text('Excel'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _downloadAndShare('csv'),
                          child: const Text('CSV'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => _downloadAndShare('serials'),
                          child: const Text('_Serial.txt'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Serial Results List
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      hintText: 'ค้นหา Serial / Model / Tracking...',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onChanged: (v) => setState(() => _resultQuery = v),
                  ),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'all', label: Text('ทั้งหมด')),
                      ButtonSegment(value: 'fail', label: Text('Fail')),
                      ButtonSegment(value: 'odd', label: Text('หลุดชุด')),
                      ButtonSegment(value: 'missing', label: Text('ไม่พบ')),
                    ],
                    selected: {_resultFilter},
                    onSelectionChanged: (s) => setState(() => _resultFilter = s.first),
                  ),
                  const SizedBox(height: 10),
                  if (_resultFilter == 'missing') ...[
                    if (filteredMissing.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Center(child: Text('ไม่มีรายการที่ไม่พบข้อมูล')),
                      )
                    else
                      ...filteredMissing.map(
                        (m) => ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                          title: Text(
                            m['number'].toString(),
                            style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${m['tray'] != null ? 'TRAY ${m['tray']} ตัวที่ ${m['slot']} · ' : ''}${m['note'] ?? 'ไม่พบในระบบ'}',
                          ),
                          trailing: _StatusPill(status: m['status'].toString()),
                        ),
                      ),
                  ] else ...[
                    if (filteredSerials.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Center(child: Text('ไม่พบรายการผลลัพธ์')),
                      )
                    else
                      ...filteredSerials.map((s) {
                        final latestFail = s['latest_fail'] == true;
                        final everFail = s['ever_failed'] == true;
                        final isOdd = s['is_odd'] == true;
                        return Card(
                          elevation: 0,
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: Theme.of(context).colorScheme.outlineVariant,
                            ),
                          ),
                          child: ListTile(
                            onTap: () => showModalBottomSheet(
                              context: context,
                              isScrollControlled: true,
                              builder: (_) => HistoryBottomSheet(item: s),
                            ),
                            title: Text(
                              s['serial'].toString(),
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                            subtitle: Text(
                              '${s['tray'] != null ? 'T${s['tray']}-${s['slot'].toString().padLeft(2, '0')} · ' : ''}'
                              '${s['model']} · TRK ${s['tracking']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Wrap(
                              spacing: 4,
                              children: [
                                if (isOdd) const _StatusPill(status: 'fail', labelOverride: 'หลุดชุด'),
                                _StatusPill(
                                  status: latestFail ? 'fail' : (everFail ? 'not_found' : 'done'),
                                  labelOverride: latestFail ? 'ยัง Fail' : (everFail ? 'Fail→Pass' : 'Pass'),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickActionTile({
    required IconData icon,
    required String label,
    required Color color,
    required Color bgColor,
    required VoidCallback onTap,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark ? color.withValues(alpha: 0.14) : bgColor,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- TAB 5: SETTINGS & SERVER CONNECTION --------------------------

  Widget _buildSettingsTab(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Branded TraceFlow Logo Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF0EA5E9).withValues(alpha: 0.24),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Image.asset('assets/logo.png', width: 56, height: 56, fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'TraceFlow Mobile v2.5.1',
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'MES Traceability & Auto SIIX 4 โหมด',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: _connected ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          _connected ? '● เชื่อมต่อ PC Server แล้ว' : '● ยังไม่เชื่อมต่อ PC Server',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _connected ? const Color(0xFF059669) : const Color(0xFFDC2626),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // PC Server Connection Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('เชื่อมต่อ PC Server ในโรงงาน', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 6),
                const Text(
                  'ใส่ IP ของเครื่อง PC ที่รัน web_server.py (ใช้ได้ทั้ง http:// และ https:// กล้องทำงานได้ทั้งคู่!)',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _serverUrlCtrl,
                  style: const TextStyle(fontFamily: 'monospace'),
                  decoration: const InputDecoration(
                    labelText: 'Server URL',
                    hintText: 'https://10.0.164.2:8000',
                    isDense: true,
                  ),
                ),
                if (_connectionError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _connectionError!,
                    style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 12),
                  ),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _loading ? null : () => _saveServerUrl(_serverUrlCtrl.text),
                    icon: const Icon(Icons.link_rounded),
                    label: Text(_loading ? 'กำลังเชื่อมต่อ...' : 'บันทึกและทดสอบการเชื่อมต่อ'),
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // MES Auth Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('บัญชี MES Traceability', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 10),
                TextField(
                  controller: _loginUserCtrl,
                  decoration: const InputDecoration(
                    labelText: 'User ID หรือ Email',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _loginPassCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'รหัสผ่าน (เก็บใน RAM ชั่วคราว ไม่บันทึกไฟล์)',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          try {
                            await _api.login(
                              username: _loginUserCtrl.text.trim(),
                              password: _loginPassCtrl.text,
                              mockMode: false,
                            );
                            _loginPassCtrl.clear();
                            _toast('เข้าสู่ระบบ MES สำเร็จ', isSuccess: true);
                            await _refreshState();
                          } catch (e) {
                            _toast('เข้าสู่ระบบไม่สำเร็จ: $e', isError: true);
                          }
                        },
                        child: const Text('เข้าสู่ระบบจริง'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () async {
                          try {
                            await _api.login(mockMode: true);
                            _toast('เปลี่ยนเป็นโหมดทดสอบ (Mock) แล้ว', isSuccess: true);
                            await _refreshState();
                          } catch (e) {
                            _toast(e.toString(), isError: true);
                          }
                        },
                        child: const Text('โหมดทดสอบ (Mock)'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        // MES & Tray Config Card
        Card(
          child: Padding(
            padding: const EdgeInsets.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('ตั้งค่าระบบและขนาดถาด', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 10),
                TextField(
                  controller: _cfgUrlCtrl,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(labelText: 'URL หน้า Traceability', border: OutlineInputBorder(), isDense: true),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _cfgWbsCtrl,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(labelText: 'กรอง WBS (คั่นด้วย ,)', border: OutlineInputBorder(), isDense: true),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cfgDaysCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'ย้อนหลัง (วัน)', border: OutlineInputBorder(), isDense: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _cfgDelayCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(labelText: 'หน่วงเวลา (วิ)', border: OutlineInputBorder(), isDense: true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cfgRetriesCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Retry สูงสุด', border: OutlineInputBorder(), isDense: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _cfgTimeoutCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Timeout (วิ)', border: OutlineInputBorder(), isDense: true),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _cfgTraysCtrl,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(labelText: 'ขนาดถาด (PCB=24, Radome=18)', border: OutlineInputBorder(), isDense: true),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF15803D)),
                    onPressed: () async {
                      try {
                        final updated = await _api.updateSettings({
                          'trace_url': _cfgUrlCtrl.text.trim(),
                          'wbs_filter': _cfgWbsCtrl.text,
                          'days_back': int.tryParse(_cfgDaysCtrl.text) ?? 180,
                          'delay_seconds': double.tryParse(_cfgDelayCtrl.text) ?? 0.5,
                          'max_retries': int.tryParse(_cfgRetriesCtrl.text) ?? 2,
                          'timeout_seconds': int.tryParse(_cfgTimeoutCtrl.text) ?? 30,
                          'tray_sizes': _cfgTraysCtrl.text,
                        });
                        _applySnapshot(updated);
                        _toast('บันทึกการตั้งค่าแล้ว', isSuccess: true);
                      } catch (e) {
                        _toast(e.toString(), isError: true);
                      }
                    },
                    child: const Text('บันทึกการตั้งค่า'),
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFB91C1C),
            minimumSize: const Size.fromHeight(46),
          ),
          onPressed: () async {
            final confirm = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('ล้างฐานข้อมูล'),
                content: const Text('ระบบจะสำรองไฟล์ Backup เก็บไว้ในโฟลเดอร์ Backups ก่อนลบ tracking.db ยืนยันไหม?'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('ยกเลิก')),
                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('สำรองแล้วล้าง')),
                ],
              ),
            );
            if (confirm == true) {
              try {
                final res = await _api.clearDb(backup: true);
                _toast('ล้าง DB แล้ว (สำรอง: ${res['backup']})', isSuccess: true);
                await _refreshState();
                await _loadResults();
              } catch (e) {
                _toast(e.toString(), isError: true);
              }
            }
          },
          icon: const Icon(Icons.backup_rounded),
          label: const Text('สำรองข้อมูล (Backup) แล้วล้างฐานข้อมูล'),
        ),
      ],
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String status;
  final String? labelOverride;

  const _StatusPill({required this.status, this.labelOverride});

  @override
  Widget build(BuildContext context) {
    final (bg, fg, txt) = switch (status) {
      'done' => (const Color(0xFFDCFCE7), const Color(0xFF15803D), 'เดิม'),
      'fail' || 'error' => (const Color(0xFFFEE2E2), const Color(0xFFB91C1C), status == 'fail' ? 'Fail' : 'พลาด'),
      'not_found' => (const Color(0xFFFEF3C7), const Color(0xFFB45309), 'ไม่พบ'),
      _ => (const Color(0xFFE0F2FE), const Color(0xFF0369A1), 'ใหม่'),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Text(
        labelOverride ?? txt,
        style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _MiniCountTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _MiniCountTile({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Column(
          children: [
            Text(label, style: const TextStyle(fontSize: 11.5)),
            const SizedBox(height: 2),
            Text(
              value,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KpiTile extends StatelessWidget {
  final String label;
  final String value;
  final String sub;
  final Color? accent;

  const _KpiTile({
    required this.label,
    required this.value,
    required this.sub,
    this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(label, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(
              value,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 24,
                fontWeight: FontWeight.w700,
                color: accent ?? theme.colorScheme.onSurface,
              ),
            ),
            Text(
              sub,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
