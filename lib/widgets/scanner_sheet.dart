import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// โหมดการทำงานของหน้าสแกน: ค้นหาเรียลไทม์ หรือ สแกนเก็บไว้ในชุด
enum MobileScanMode { realtime, save }

/// ผลลัพธ์จาก callback หลังส่งเลขที่สแกนไปยัง PC Server
class ScanFeedbackResult {
  final bool ok;
  final bool trayFull;
  final String badge;
  final String code;
  final String nextSlotText;
  final int totalCount;

  // ข้อมูลเสริมสำหรับโหมดสแกนและค้นหาเรียลไทม์
  final String? verdict; // PASS | FAIL | NOT_FOUND | ERROR
  final String? subtitle;
  final String? detailLine;
  final String? sourceTag;

  const ScanFeedbackResult({
    required this.ok,
    required this.trayFull,
    required this.badge,
    required this.code,
    required this.nextSlotText,
    required this.totalCount,
    this.verdict,
    this.subtitle,
    this.detailLine,
    this.sourceTag,
  });
}

/// หน้ากล้องสแกนบาร์โค้ด Native เต็มจอ (ML Kit) รองรับทั้งโหมด "ค้นหาสด" และ "เก็บไว้"
class NativeScannerScreen extends StatefulWidget {
  final Future<ScanFeedbackResult> Function(String code, MobileScanMode mode) onScanCode;
  final MobileScanMode initialMode;
  final ValueChanged<MobileScanMode>? onModeChanged;
  final String initialNextSlot;
  final int initialCount;
  final bool soundEnabled;
  final VoidCallback onToggleSound;

  const NativeScannerScreen({
    super.key,
    required this.onScanCode,
    required this.initialMode,
    this.onModeChanged,
    required this.initialNextSlot,
    required this.initialCount,
    required this.soundEnabled,
    required this.onToggleSound,
  });

  @override
  State<NativeScannerScreen> createState() => _NativeScannerScreenState();
}

class _NativeScannerScreenState extends State<NativeScannerScreen>
    with SingleTickerProviderStateMixin {
  late final MobileScannerController _scannerCtrl;
  late final AnimationController _laserCtrl;

  late MobileScanMode _mode;
  bool _torchOn = false;
  late bool _soundOn;
  bool _busy = false;
  bool _searchingLive = false;
  String _searchingCode = '';
  String _lastCode = '';
  DateTime _lastScanAt = DateTime.fromMillisecondsSinceEpoch(0);

  late String _nextSlotText;
  late int _count;

  bool _showFlash = false;
  bool _flashOk = true;
  String _flashBadge = '';
  String _flashCode = '';
  Timer? _flashTimer;

  // การ์ดผลลัพธ์เรียลไทม์ที่แสดงค้างไว้ด้านล่างในหน้ากล้อง
  ScanFeedbackResult? _liveResult;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _soundOn = widget.soundEnabled;
    _nextSlotText = widget.initialNextSlot;
    _count = widget.initialCount;

    _scannerCtrl = MobileScannerController(
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
      torchEnabled: false,
      formats: const [
        BarcodeFormat.code128,
        BarcodeFormat.code39,
        BarcodeFormat.qrCode,
        BarcodeFormat.dataMatrix,
        BarcodeFormat.ean13,
        BarcodeFormat.ean8,
        BarcodeFormat.pdf417,
      ],
    );

    _laserCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1700),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _flashTimer?.cancel();
    _laserCtrl.dispose();
    _scannerCtrl.dispose();
    super.dispose();
  }

  void _switchMode(MobileScanMode next) {
    if (_mode == next) return;
    setState(() {
      _mode = next;
      _lastCode = '';
      _showFlash = false;
    });
    widget.onModeChanged?.call(next);
  }

  Future<void> _handleDetect(BarcodeCapture capture) async {
    if (_busy || capture.barcodes.isEmpty) return;
    final raw = capture.barcodes.first.rawValue?.trim() ?? '';
    if (raw.isEmpty) return;

    final now = DateTime.now();
    if (raw == _lastCode && now.difference(_lastScanAt).inMilliseconds < 2200) {
      return;
    }

    _busy = true;
    _lastCode = raw;
    _lastScanAt = now;

    if (_mode == MobileScanMode.realtime && mounted) {
      setState(() {
        _searchingLive = true;
        _searchingCode = raw;
      });
    }

    try {
      final res = await widget.onScanCode(raw, _mode);
      if (!mounted) return;
      setState(() {
        _searchingLive = false;
        _flashOk = res.ok;
        _flashBadge = res.badge;
        _flashCode = res.code;
        if (res.totalCount >= 0) {
          _count = res.totalCount;
        }
        if (res.nextSlotText.isNotEmpty && res.nextSlotText != '-') {
          _nextSlotText = res.nextSlotText;
        }
        if (_mode == MobileScanMode.realtime) {
          _liveResult = res;
          _showFlash = false;
        } else {
          _showFlash = true;
        }
      });

      if (_mode == MobileScanMode.save) {
        _flashTimer?.cancel();
        _flashTimer = Timer(
          Duration(milliseconds: res.ok ? 850 : 1250),
          () {
            if (mounted) setState(() => _showFlash = false);
          },
        );
      }
    } finally {
      if (mounted && _searchingLive) {
        setState(() => _searchingLive = false);
      }
      await Future.delayed(const Duration(milliseconds: 350));
      _busy = false;
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _scannerCtrl.toggleTorch();
      setState(() => _torchOn = !_torchOn);
    } catch (_) {}
  }

  Color _verdictColor(String? verdict) {
    switch (verdict) {
      case 'PASS':
        return const Color(0xFF15803D);
      case 'FAIL':
        return const Color(0xFFDC2626);
      case 'NOT_FOUND':
        return const Color(0xFFD97706);
      default:
        return const Color(0xFFB91C1C);
    }
  }

  IconData _verdictIcon(String? verdict) {
    switch (verdict) {
      case 'PASS':
        return Icons.check_circle_rounded;
      case 'FAIL':
        return Icons.cancel_rounded;
      case 'NOT_FOUND':
        return Icons.help_outline_rounded;
      default:
        return Icons.error_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isRealtime = _mode == MobileScanMode.realtime;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _scannerCtrl,
            onDetect: _handleDetect,
          ),

          // Viewfinder + เส้นเลเซอร์เคลื่อนไหว
          Center(
            child: Transform.translate(
              offset: Offset(0, isRealtime && _liveResult != null ? -42 : 0),
              child: SizedBox(
                width: 290,
                height: 155,
                child: Stack(
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: _showFlash
                              ? (_flashOk ? const Color(0xFF22C55E) : const Color(0xFFEF4444))
                              : (isRealtime ? const Color(0xFF10B981) : const Color(0xFF38BDF8)),
                          width: 2.5,
                        ),
                      ),
                    ),
                    AnimatedBuilder(
                      animation: _laserCtrl,
                      builder: (_, _) {
                        return Positioned(
                          left: 10,
                          right: 10,
                          top: 14 + (_laserCtrl.value * 124),
                          child: Container(
                            height: 2.5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(99),
                              gradient: LinearGradient(
                                colors: isRealtime
                                    ? const [
                                        Colors.transparent,
                                        Color(0xFF34D399),
                                        Color(0xFF10B981),
                                        Color(0xFF34D399),
                                        Colors.transparent,
                                      ]
                                    : const [
                                        Colors.transparent,
                                        Color(0xFF38BDF8),
                                        Color(0xFF4ADE80),
                                        Color(0xFF38BDF8),
                                        Colors.transparent,
                                      ],
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: isRealtime
                                      ? const Color(0xAA10B981)
                                      : const Color(0xAA38BDF8),
                                  blurRadius: 10,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    if (_searchingLive)
                      Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.82),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFF34D399)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Color(0xFF34D399),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'ค้นหาสด $_searchingCode...',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // แฟลชสีเขียว/แดงตอนสแกนติดในโหมด "เก็บไว้"
          IgnorePointer(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 160),
              opacity: _showFlash ? 1.0 : 0.0,
              child: Container(
                color: _flashOk
                    ? const Color(0xCC15803D)
                    : const Color(0xD9B91C1C),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _flashOk ? Icons.check_circle_rounded : Icons.error_rounded,
                      color: Colors.white,
                      size: 56,
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black26,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        _flashBadge,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _flashCode,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontFamily: 'monospace',
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // แถบควบคุมด้านบน (สลับโหมด + สถานะ + ไฟฉาย + เสียง + ปิด)
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.70),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.white24),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isRealtime ? '⚡ โหมดสแกน & ค้นหาสด' : 'ถัดไป: $_nextSlotText',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14.5,
                                  ),
                                ),
                                Text(
                                  isRealtime
                                      ? 'สแกนปุ๊บโชว์ผล PASS/FAIL ทันที'
                                      : 'เก็บไว้ในชุดแล้ว $_count ตัว',
                                  style: const TextStyle(
                                    color: Color(0xFFCBD5E1),
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _HudCircleBtn(
                          icon: _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                          active: _torchOn,
                          onTap: _toggleTorch,
                        ),
                        const SizedBox(width: 8),
                        _HudCircleBtn(
                          icon: _soundOn ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                          active: _soundOn,
                          onTap: () {
                            widget.onToggleSound();
                            setState(() => _soundOn = !_soundOn);
                          },
                        ),
                        const SizedBox(width: 8),
                        _HudCircleBtn(
                          icon: Icons.close_rounded,
                          active: false,
                          onTap: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // ปุ่มสลับ 2 โหมดทันทีจากในหน้ากล้อง
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _ModeChip(
                            label: '⚡ สแกน & ค้นหาสด',
                            selected: isRealtime,
                            activeColor: const Color(0xFF059669),
                            onTap: () => _switchMode(MobileScanMode.realtime),
                          ),
                          const SizedBox(width: 4),
                          _ModeChip(
                            label: '📦 สแกน & เก็บไว้',
                            selected: !isRealtime,
                            activeColor: const Color(0xFF0284C7),
                            onTap: () => _switchMode(MobileScanMode.save),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ด้านล่าง: การ์ดผลลัพธ์สด (โหมดค้นหาสด) หรือ คำแนะนำ (โหมดเก็บไว้)
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                child: isRealtime && _liveResult != null
                    ? _buildLiveHudCard(_liveResult!)
                    : Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Text(
                          isRealtime
                              ? 'เล็งบาร์โค้ดเพื่อค้นหาผล PASS / FAIL แบบเรียลไทม์ทันที'
                              : 'เล็งบาร์โค้ด / QR / DataMatrix — สแกนเก็บต่อเนื่องได้ทันที',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveHudCard(ScanFeedbackResult res) {
    final color = _verdictColor(res.verdict);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xEE0F172A),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color, width: 2),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_verdictIcon(res.verdict), color: Colors.white, size: 16),
                    const SizedBox(width: 5),
                    Text(
                      res.badge,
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
              if ((res.sourceTag ?? '').isNotEmpty)
                Text(
                  res.sourceTag!,
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            res.code,
            style: const TextStyle(
              color: Colors.white,
              fontFamily: 'monospace',
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          if ((res.subtitle ?? '').isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              res.subtitle!,
              style: const TextStyle(
                color: Color(0xFF38BDF8),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if ((res.detailLine ?? '').isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              res.detailLine!,
              style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final Color activeColor;
  final VoidCallback onTap;

  const _ModeChip({
    required this.label,
    required this.selected,
    required this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(99),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : const Color(0xFFCBD5E1),
            fontWeight: FontWeight.w700,
            fontSize: 12.5,
          ),
        ),
      ),
    );
  }
}

class _HudCircleBtn extends StatelessWidget {
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  const _HudCircleBtn({
    required this.icon,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? const Color(0xFF0EA5E9) : Colors.black.withValues(alpha: 0.68),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white24),
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}
