import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/api_client.dart';
import '../services/feedback_service.dart';
import 'scanner_sheet.dart';

/// แท็บ Auto SIIX ครบทั้ง 4 โหมด (สแกนบาร์โค้ดเลือก Serial ในหน้านี้ได้ทันที + สั่งรันบน PC Server)
class AutoSiixTab extends StatefulWidget {
  final TraceFlowApiClient api;
  final bool connected;
  final int batchCount;
  final bool soundEnabled;
  final VoidCallback? onToggleSound;
  final void Function(String msg, {bool isError, bool isSuccess}) onToast;
  final ValueChanged<bool> onRunningChanged;

  const AutoSiixTab({
    super.key,
    required this.api,
    required this.connected,
    required this.batchCount,
    this.soundEnabled = true,
    this.onToggleSound,
    required this.onToast,
    required this.onRunningChanged,
  });

  @override
  State<AutoSiixTab> createState() => AutoSiixTabState();
}

class AutoSiixTabState extends State<AutoSiixTab> {
  String _mode = 'trace'; // trace | rework | cancel | analysis
  Map<String, dynamic>? _state;
  Timer? _pollTimer;
  bool _optionsLoaded = false;
  bool _submitting = false;
  bool _pollBusy = false;

  // Options from server
  String _procFromWeb = '(ตามที่เลือกไว้ในเว็บ)';
  List<String> _processes = const [
    '(ตามที่เลือกไว้ในเว็บ)',
    'DISPENSING SEALANT',
    'UV CURING',
    'AOI SEALANT',
    'TIGHTNESS TEST',
    'BAD PART SEPARATION',
  ];
  List<String> _defects = const ['NG from Previous Process'];
  List<String> _actions = const ['Rework (Normal)'];

  // 1) Trace Record fields
  final _trackingCtrl = TextEditingController();
  String _traceJudge = '(ตามที่เลือกไว้ในเว็บ)';
  bool _traceVerify = true;

  // 2) Rework 13 Steps fields
  final _rwErrCtrl = TextEditingController(text: 'REWORK');
  final _rwPosCtrl = TextEditingController();
  String _rwDefect = 'NG from Previous Process';
  String _rwAction = 'Rework (Normal)';

  // 3) Cancel SN fields
  String _cancelProc = '(ตามที่เลือกไว้ในเว็บ)';
  String _cancelMode = 'single';
  bool _cancelTryNext = true;
  bool _cancelStopOne = false;

  // สแกน / เลือก Serial ในหน้า Auto โดยตรง (ใช้ได้ทั้ง Cancel SN และทุกโหมด Auto)
  final _autoScanCtrl = TextEditingController();
  final List<String> _scannedSerials = [];
  final Set<String> _selectedSerials = {};

  @override
  void initState() {
    super.initState();
    if (widget.connected) {
      refresh();
    }
  }

  @override
  void didUpdateWidget(covariant AutoSiixTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.connected && !oldWidget.connected) {
      refresh();
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _trackingCtrl.dispose();
    _rwErrCtrl.dispose();
    _rwPosCtrl.dispose();
    _autoScanCtrl.dispose();
    super.dispose();
  }

  Future<ScanFeedbackResult> _addScannedSerial(String rawCode) async {
    final code = rawCode.trim();
    if (code.isEmpty) {
      return const ScanFeedbackResult(
        ok: false,
        trayFull: false,
        badge: 'ค่าว่าง',
        code: '',
        nextSlotText: '-',
        totalCount: 0,
      );
    }
    if (_scannedSerials.contains(code)) {
      await FeedbackService.error(sound: widget.soundEnabled);
      return ScanFeedbackResult(
        ok: false,
        trayFull: false,
        badge: 'สแกนซ้ำแล้ว (#${_scannedSerials.indexOf(code) + 1})',
        code: code,
        nextSlotText: 'คิว Auto ${_scannedSerials.length} ตัว',
        totalCount: _scannedSerials.length,
      );
    }
    if (mounted) {
      setState(() {
        _scannedSerials.add(code);
        _selectedSerials.add(code);
      });
    }
    await FeedbackService.ok(sound: widget.soundEnabled);
    return ScanFeedbackResult(
      ok: true,
      trayFull: false,
      badge: 'เพิ่มเข้าคิว Auto (#${_scannedSerials.length})',
      code: code,
      nextSlotText: 'คิว Auto ${_scannedSerials.length} ตัว',
      totalCount: _scannedSerials.length,
    );
  }

  Future<void> _openAutoScanner() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => NativeScannerScreen(
          initialMode: MobileScanMode.save,
          initialNextSlot: 'คิว Auto ${_scannedSerials.length} ตัว',
          initialCount: _scannedSerials.length,
          soundEnabled: widget.soundEnabled,
          onToggleSound: widget.onToggleSound ?? () {},
          onScanCode: (code, _) => _addScannedSerial(code),
        ),
      ),
    );
  }

  void _addManualAutoSerial(String raw) {
    final lines = raw
        .split(RegExp(r'[\r\n,;]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (lines.isEmpty) return;
    var added = 0;
    setState(() {
      for (final sn in lines) {
        if (!_scannedSerials.contains(sn)) {
          _scannedSerials.add(sn);
          _selectedSerials.add(sn);
          added++;
        }
      }
    });
    _autoScanCtrl.clear();
    if (added > 0) {
      widget.onToast('เพิ่ม $added Serial เข้าคิว Auto แล้ว', isSuccess: true);
    } else {
      widget.onToast('Serial ซ้ำกับที่มีอยู่ในคิวแล้ว', isError: true);
    }
  }

  Future<void> refresh({bool silent = true}) async {
    if (!widget.connected) return;
    if (silent && _pollBusy) return;
    _pollBusy = true;
    try {
      final data = await widget.api.getAutoState();
      if (!mounted) return;
      _applyAutoState(data);
    } catch (e) {
      if (!silent) {
        widget.onToast('โหลดสถานะ Auto SIIX ไม่ได้: $e', isError: true);
      }
    } finally {
      _pollBusy = false;
    }
  }

  void _applyAutoState(Map<String, dynamic> data) {
    final job = (data['job'] as Map<String, dynamic>? ?? {});
    final running = job['running'] == true;

    setState(() {
      _state = data;
      if (!_optionsLoaded) {
        final procWeb = data['proc_from_web']?.toString() ?? _procFromWeb;
        final defProcs = ((data['default_processes'] as List?) ?? [])
            .map((e) => e.toString())
            .toList();
        final allProcs = <String>[procWeb, ...defProcs];

        final defects = ((data['defect_options'] as List?) ?? [])
            .map((e) => e.toString())
            .toList();
        final actions = ((data['action_options'] as List?) ?? [])
            .map((e) => e.toString())
            .toList();

        _procFromWeb = procWeb;
        if (allProcs.isNotEmpty) {
          _processes = allProcs;
          _traceJudge = procWeb;
          _cancelProc = procWeb;
        }
        if (defects.isNotEmpty) {
          _defects = defects;
          final defDef = data['default_defect']?.toString() ?? defects.first;
          _rwDefect = defects.contains(defDef) ? defDef : defects.first;
        }
        if (actions.isNotEmpty) {
          _actions = actions;
          final defAct = data['default_action']?.toString() ?? actions.first;
          _rwAction = actions.contains(defAct) ? defAct : actions.first;
        }
        final defErr = data['default_error_msg']?.toString();
        if (defErr != null && defErr.isNotEmpty) {
          _rwErrCtrl.text = defErr;
        }
        _optionsLoaded = true;
      }
    });

    widget.onRunningChanged(running);

    if (running && _pollTimer == null) {
      _pollTimer = Timer.periodic(const Duration(milliseconds: 900), (_) {
        refresh(silent: true);
      });
    } else if (!running && _pollTimer != null) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _startJob() async {
    if (!widget.connected) {
      widget.onToast('กรุณาเชื่อมต่อ PC Server ในแท็บตั้งค่าก่อน', isError: true);
      return;
    }
    final chosenSerials = _scannedSerials.where(_selectedSerials.contains).toList();
    if (_scannedSerials.isNotEmpty && chosenSerials.isEmpty) {
      widget.onToast('กรุณาติ๊กเลือก Serial อย่างน้อย 1 ตัว หรือกดล้างคิว', isError: true);
      return;
    }
    final sendSerials = chosenSerials.isNotEmpty ? chosenSerials : null;
    setState(() => _submitting = true);
    try {
      Map<String, dynamic> res;
      if (_mode == 'trace') {
        res = await widget.api.startAutoTraceRecord(
          tracking: _trackingCtrl.text.trim(),
          judge: _traceJudge,
          verify: _traceVerify,
          serials: sendSerials,
        );
      } else if (_mode == 'rework') {
        res = await widget.api.startAutoRework(
          errorMsg: _rwErrCtrl.text.trim(),
          position: _rwPosCtrl.text.trim(),
          defect: _rwDefect,
          action: _rwAction,
          serials: sendSerials,
        );
      } else if (_mode == 'cancel') {
        res = await widget.api.startAutoCancelSn(
          startProcess: _cancelProc,
          cancelMode: _cancelMode,
          tryNext: _cancelTryNext,
          stopAfterOne: _cancelStopOne,
          serials: sendSerials,
        );
      } else {
        res = await widget.api.startAutoAnalysis(serials: sendSerials);
      }
      widget.onToast(
        'เริ่มโหมด ${res['mode']} (${res['total']} Serial)',
        isSuccess: true,
      );
      await refresh(silent: true);
    } catch (e) {
      widget.onToast(e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _stopGraceful() async {
    try {
      await widget.api.stopAuto();
      widget.onToast('สั่งหยุดแล้ว (จะหยุดหลังทำตัวปัจจุบันเสร็จ)');
      await refresh(silent: true);
    } catch (e) {
      widget.onToast(e.toString(), isError: true);
    }
  }

  Future<void> _stopEmergency() async {
    try {
      await widget.api.emergencyStopAuto();
      widget.onToast('สั่งหยุดฉุกเฉินทันที!', isError: true);
      await refresh(silent: true);
    } catch (e) {
      widget.onToast(e.toString(), isError: true);
    }
  }

  Future<void> _downloadAndShareFile(String filename) async {
    widget.onToast('กำลังดาวน์โหลด $filename...');
    try {
      final bytes = await widget.api.downloadAutoFile(filename);
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$filename');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path)],
          text: 'ผลลัพธ์ Auto SIIX ($filename)',
        ),
      );
    } catch (e) {
      widget.onToast('ดาวน์โหลดไม่สำเร็จ: $e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final job = (_state?['job'] as Map<String, dynamic>? ?? {});
    final running = job['running'] == true;
    final done = (job['done'] as num?)?.toInt() ?? 0;
    final total = (job['total'] as num?)?.toInt() ?? 0;
    final pct = total > 0 ? (done / total).clamp(0.0, 1.0) : (running ? 0.15 : 0.0);
    final logs = (job['logs'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final files = (_state?['files'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
    final batchCount = (_state?['batch_count'] as num?)?.toInt() ?? widget.batchCount;
    final selectedCount = _scannedSerials.where(_selectedSerials.contains).length;
    final badgeLabel = _scannedSerials.isNotEmpty
        ? 'เลือก $selectedCount/${_scannedSerials.length} ตัว (หน้า Auto)'
        : '$batchCount Serial จากแท็บสแกน';

    return RefreshIndicator(
      onRefresh: () => refresh(silent: false),
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          // 1) การ์ดสแกนและเลือก Serial ในหน้า Auto โดยตรง
          Card(
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.qr_code_scanner_rounded, size: 20, color: Color(0xFF0284C7)),
                          SizedBox(width: 7),
                          Text(
                            'สแกน / เลือก Serial',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                        ],
                      ),
                      if (_scannedSerials.isNotEmpty)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () {
                                setState(() {
                                  if (selectedCount == _scannedSerials.length) {
                                    _selectedSerials.clear();
                                  } else {
                                    _selectedSerials.addAll(_scannedSerials);
                                  }
                                });
                              },
                              child: Text(
                                selectedCount == _scannedSerials.length ? 'ยกเลิกทั้งหมด' : 'เลือกทั้งหมด',
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFFDC2626),
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () {
                                setState(() {
                                  _scannedSerials.clear();
                                  _selectedSerials.clear();
                                });
                              },
                              child: const Text('ล้างคิว', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF0284C7),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                      ),
                      onPressed: running ? null : _openAutoScanner,
                      icon: const Icon(Icons.camera_alt_rounded, size: 21),
                      label: const Text(
                        'เปิดกล้องสแกน Serial เข้าคิว Auto',
                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _autoScanCtrl,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5),
                          decoration: const InputDecoration(
                            hintText: 'หรือยิง/พิมพ์ Serial แล้วกด Enter...',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          onSubmitted: _addManualAutoSerial,
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: () => _addManualAutoSerial(_autoScanCtrl.text),
                        child: const Text('เพิ่ม'),
                      ),
                    ],
                  ),
                  if (_scannedSerials.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'แตะที่ Serial เพื่อติ๊กเลือก/เอาออกก่อนกดเริ่มทำงาน ($selectedCount/${_scannedSerials.length} ตัว):',
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _scannedSerials.map((sn) {
                        final checked = _selectedSerials.contains(sn);
                        return InputChip(
                          label: Text(
                            sn,
                            style: const TextStyle(fontFamily: 'monospace', fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          selected: checked,
                          showCheckmark: true,
                          onSelected: (v) {
                            setState(() {
                              if (v) {
                                _selectedSerials.add(sn);
                              } else {
                                _selectedSerials.remove(sn);
                              }
                            });
                          },
                          onDeleted: () {
                            setState(() {
                              _scannedSerials.remove(sn);
                              _selectedSerials.remove(sn);
                            });
                          },
                        );
                      }).toList(),
                    ),
                  ] else ...[
                    const SizedBox(height: 8),
                    Text(
                      'หากยังไม่ได้สแกนในหน้านี้ ระบบจะใช้ $batchCount Serial จากแท็บ "สแกน" ให้อัตโนมัติ',
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                    ),
                  ],
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Main Mode & Parameters Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.asset(
                              'assets/logo.png',
                              width: 26,
                              height: 26,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text(
                            'Auto SIIX (4 โหมด)',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                          ),
                        ],
                      ),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            badgeLabel,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 2x2 Mode Selector
                  Row(
                    children: [
                      Expanded(child: _modeBtn('trace', 'Trace Record', Icons.fact_check_outlined)),
                      const SizedBox(width: 8),
                      Expanded(child: _modeBtn('rework', 'Rework 13 ขั้น', Icons.build_circle_outlined)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: _modeBtn('cancel', 'Cancel SN', Icons.cancel_outlined)),
                      const SizedBox(width: 8),
                      Expanded(child: _modeBtn('analysis', 'Trace Analysis', Icons.science_outlined)),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Divider(height: 1),
                  const SizedBox(height: 14),

                  // Mode-specific form
                  if (_mode == 'trace') _buildTraceForm(),
                  if (_mode == 'rework') _buildReworkForm(),
                  if (_mode == 'cancel') _buildCancelForm(),
                  if (_mode == 'analysis') _buildAnalysisInfo(theme),

                  const SizedBox(height: 14),

                  // Action Buttons: Start / Stop / Emergency Stop
                  Row(
                    children: [
                      Expanded(
                        flex: 4,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF15803D),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: (running || _submitting) ? null : _startJob,
                          icon: const Icon(Icons.play_arrow_rounded, size: 20),
                          label: Text(
                            _scannedSerials.isNotEmpty ? 'เริ่มทำงาน ($selectedCount ตัว)' : 'เริ่มทำงาน',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFB91C1C),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: running ? _stopGraceful : null,
                          child: const Text('■ หยุด', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFB91C1C),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                          ),
                          onPressed: running ? _stopEmergency : null,
                          child: const Text('‼ ฉุกเฉิน', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Live Progress & Log Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'สถานะ Auto SIIX บน PC',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                      Text(
                        '${(pct * 100).round()}%',
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    job['message']?.toString() ?? 'พร้อมใช้งาน',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: running && total == 0 ? null : pct,
                      minHeight: 8,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    height: 210,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D1420),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: logs.isEmpty
                        ? const Center(
                            child: Text(
                              'ยังไม่มีบันทึกการทำงาน Auto SIIX',
                              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
                            ),
                          )
                        : ListView.builder(
                            reverse: true,
                            itemCount: logs.length,
                            itemBuilder: (_, idx) {
                              final entry = logs[logs.length - 1 - idx];
                              final lvl = entry['level']?.toString() ?? 'info';
                              final color = lvl == 'ok'
                                  ? const Color(0xFF4ADE80)
                                  : lvl == 'warn'
                                      ? const Color(0xFFFBBF24)
                                      : lvl == 'err'
                                          ? const Color(0xFFF87171)
                                          : const Color(0xFFE2E8F0);
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  '[${entry['time']}] ${entry['message']}',
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 11.5,
                                    color: color,
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Downloadable Files Card
          Card(
            child: Padding(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'ไฟล์ผลลัพธ์ (CSV / Excel / Log)',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                      ),
                      TextButton.icon(
                        onPressed: () => refresh(silent: false),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        label: const Text('รีเฟรช'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (files.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Center(
                        child: Text('ยังไม่มีไฟล์ผลลัพธ์จาก Auto SIIX'),
                      ),
                    )
                  else
                    ...files.take(20).map((f) {
                      final name = f['name']?.toString() ?? '';
                      final size = (f['size'] as num?)?.toInt() ?? 0;
                      final sizeTxt = size >= 1024
                          ? '${(size / 1024).toStringAsFixed(1)} KB'
                          : '$size B';
                      final mtime = f['mtime']?.toString() ?? '';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              name.endsWith('.xlsx')
                                  ? Icons.table_chart_rounded
                                  : Icons.description_outlined,
                              size: 20,
                              color: name.endsWith('.xlsx')
                                  ? const Color(0xFF15803D)
                                  : theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                  Text(
                                    '$mtime · $sizeTxt',
                                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            OutlinedButton(
                              onPressed: () => _downloadAndShareFile(name),
                              child: const Text('โหลด'),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeBtn(String key, String label, IconData icon) {
    final selected = _mode == key;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        backgroundColor: selected
            ? const Color(0xFF0284C7)
            : (isDark ? const Color(0xFF19263D) : const Color(0xFFF4F8FC)),
        foregroundColor: selected
            ? Colors.white
            : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155)),
        side: selected
            ? null
            : BorderSide(color: isDark ? const Color(0xFF283A56) : const Color(0xFFE2ECF7)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      ),
      onPressed: () => setState(() => _mode = key),
      icon: Icon(icon, size: 17),
      label: Text(
        label,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _buildTraceForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _trackingCtrl,
          style: const TextStyle(fontFamily: 'monospace'),
          decoration: const InputDecoration(
            labelText: 'Tracking (เช่น 1234567890-1)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          key: ValueKey('trace_$_traceJudge'),
          initialValue: _processes.contains(_traceJudge) ? _traceJudge : _processes.first,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Process / Judge',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: _processes
              .map((p) => DropdownMenuItem(value: p, child: Text(p, overflow: TextOverflow.ellipsis)))
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _traceJudge = v);
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'ตรวจซ้ำอัตโนมัติ (Trace Inquiry + Excel ชีทละ MODEL)',
            style: TextStyle(fontSize: 13),
          ),
          value: _traceVerify,
          onChanged: (v) => setState(() => _traceVerify = v),
        ),
      ],
    );
  }

  Widget _buildReworkForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _rwErrCtrl,
          decoration: const InputDecoration(
            labelText: 'Error Message (Analyze Fail)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _rwPosCtrl,
          style: const TextStyle(fontFamily: 'monospace'),
          decoration: const InputDecoration(
            labelText: 'Position (ไม่บังคับ เช่น C101)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          key: ValueKey('rw_defect_$_rwDefect'),
          initialValue: _defects.contains(_rwDefect) ? _rwDefect : _defects.first,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Defect Symptom (${_defects.length} อาการ)',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          items: _defects
              .map((d) => DropdownMenuItem(value: d, child: Text(d, overflow: TextOverflow.ellipsis)))
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _rwDefect = v);
          },
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          key: ValueKey('rw_action_$_rwAction'),
          initialValue: _actions.contains(_rwAction) ? _rwAction : _actions.first,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Rework Action',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: _actions
              .map((a) => DropdownMenuItem(value: a, child: Text(a, overflow: TextOverflow.ellipsis)))
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _rwAction = v);
          },
        ),
      ],
    );
  }

  Widget _buildCancelForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey('cancel_proc_$_cancelProc'),
          initialValue: _processes.contains(_cancelProc) ? _cancelProc : _processes.first,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Process เริ่มต้น',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: _processes
              .map((p) => DropdownMenuItem(value: p, child: Text(p, overflow: TextOverflow.ellipsis)))
              .toList(),
          onChanged: (v) {
            if (v != null) setState(() => _cancelProc = v);
          },
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          key: ValueKey('cancel_mode_$_cancelMode'),
          initialValue: _cancelMode,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Cancel Mode',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: const [
            DropdownMenuItem(value: 'single', child: Text('Single (ยกเลิกเฉพาะ Process นี้)')),
            DropdownMenuItem(value: 'cascade', child: Text('Cascade (ยกเลิกต่อเนื่องทุก Process ถัดไป)')),
            DropdownMenuItem(value: 'web', child: Text('ตามที่เลือกไว้ในเว็บ')),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _cancelMode = v);
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Already Cancelled → ลอง Process ถัดไปอัตโนมัติ',
            style: TextStyle(fontSize: 13),
          ),
          value: _cancelTryNext,
          onChanged: (v) => setState(() => _cancelTryNext = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'หยุดหลังทำ 1 Serial (ทดสอบตรวจผลก่อน)',
            style: TextStyle(fontSize: 13),
          ),
          value: _cancelStopOne,
          onChanged: (v) => setState(() => _cancelStopOne = v),
        ),
      ],
    );
  }

  Widget _buildAnalysisInfo(ThemeData theme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: const Text(
        'ค้นหา Serial (ขยาย Start Date 180 วันอัตโนมัติ) → กดดินสอ → ตรวจ Serial ใน Popup ตรงเป๊ะ → กด Update\n\n'
        'ใช้รายการ Serial ทั้งหมดที่สแกนหรือนำเข้าไว้ในแท็บ "สแกน"',
        style: TextStyle(fontSize: 12.5, height: 1.45),
      ),
    );
  }
}
