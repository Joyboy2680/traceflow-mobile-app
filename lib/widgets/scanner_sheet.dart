import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// ผลลัพธ์จาก callback หลังส่งเลขที่สแกนไปยัง PC Server
class ScanFeedbackResult {
  final bool ok;
  final bool trayFull;
  final String badge;
  final String code;
  final String nextSlotText;
  final int totalCount;

  const ScanFeedbackResult({
    required this.ok,
    required this.trayFull,
    required this.badge,
    required this.code,
    required this.nextSlotText,
    required this.totalCount,
  });
}

/// หน้ากล้องสแกนบาร์โค้ด Native เต็มจอ (ML Kit) พร้อมเส้นเลเซอร์ แฟลชสี เสียงบี๊บ สั่น และปุ่มไฟฉาย
class NativeScannerScreen extends StatefulWidget {
  final Future<ScanFeedbackResult> Function(String code) onScanCode;
  final String initialNextSlot;
  final int initialCount;
  final bool soundEnabled;
  final VoidCallback onToggleSound;

  const NativeScannerScreen({
    super.key,
    required this.onScanCode,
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

  bool _torchOn = false;
  late bool _soundOn;
  bool _busy = false;
  String _lastCode = '';
  DateTime _lastScanAt = DateTime.fromMillisecondsSinceEpoch(0);

  late String _nextSlotText;
  late int _count;

  bool _showFlash = false;
  bool _flashOk = true;
  String _flashBadge = '';
  String _flashCode = '';
  Timer? _flashTimer;

  @override
  void initState() {
    super.initState();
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

  Future<void> _handleDetect(BarcodeCapture capture) async {
    if (_busy || capture.barcodes.isEmpty) return;
    final raw = capture.barcodes.first.rawValue?.trim() ?? '';
    if (raw.isEmpty) return;

    final now = DateTime.now();
    if (raw == _lastCode && now.difference(_lastScanAt).inMilliseconds < 2100) {
      return;
    }

    _busy = true;
    _lastCode = raw;
    _lastScanAt = now;

    try {
      final res = await widget.onScanCode(raw);
      if (!mounted) return;
      setState(() {
        _flashOk = res.ok;
        _flashBadge = res.badge;
        _flashCode = res.code;
        _showFlash = true;
        if (res.ok) {
          _nextSlotText = res.nextSlotText;
          _count = res.totalCount;
        }
      });
      _flashTimer?.cancel();
      _flashTimer = Timer(
        Duration(milliseconds: res.ok ? 850 : 1250),
        () {
          if (mounted) setState(() => _showFlash = false);
        },
      );
    } finally {
      // หน่วงสั้นๆ กันยิงซ้ำติดกันทันที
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

  @override
  Widget build(BuildContext context) {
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
                            : const Color(0xFF38BDF8),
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
                            gradient: const LinearGradient(
                              colors: [
                                Colors.transparent,
                                Color(0xFF38BDF8),
                                Color(0xFF4ADE80),
                                Color(0xFF38BDF8),
                                Colors.transparent,
                              ],
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0xAA38BDF8),
                                blurRadius: 10,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),

          // แฟลชสีเขียว/แดงตอนสแกนติด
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

          // แถบควบคุมด้านบน (ตำแหน่งถัดไป + ไฟฉาย + เสียง + ปิด)
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.68),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ถัดไป: $_nextSlotText',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                            Text(
                              'สแกนแล้วทั้งหมด $_count ตัว',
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
              ),
            ),
          ),

          // คำแนะนำด้านล่าง
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: const Text(
                    'เล็งบาร์โค้ด / QR / DataMatrix ในกรอบ — สแกนต่อเนื่องได้ทันที',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 12.5),
                  ),
                ),
              ),
            ),
          ),
        ],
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
      color: active ? const Color(0xFF0284C7) : Colors.black.withValues(alpha: 0.68),
      shape: const CircleBorder(side: BorderSide(color: Colors.white24)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}
