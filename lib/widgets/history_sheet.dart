import 'package:material_ui/material_ui.dart';

/// หน้าต่างด้านล่างแสดงประวัติ History S/N ของแต่ละ Serial
class HistoryBottomSheet extends StatelessWidget {
  final Map<String, dynamic> item;

  const HistoryBottomSheet({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final serial = item['serial']?.toString() ?? '-';
    final tray = item['tray'];
    final slot = item['slot'];
    final model = item['model']?.toString() ?? '-';
    final tracking = item['tracking']?.toString() ?? '-';
    final processes = (item['processes'] as List<dynamic>? ?? [])
        .cast<Map<String, dynamic>>();

    final subtitle = [
      if (tray != null && slot != null) 'TRAY $tray ตัวที่ $slot',
      'MODEL: $model',
      'TRACKING: $tracking',
    ].join('  ·  ');

    return SafeArea(
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (context, scrollCtrl) {
          return Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            serial,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: processes.isEmpty
                    ? const Center(child: Text('ยังไม่มีประวัติ History S/N'))
                    : ListView.separated(
                        controller: scrollCtrl,
                        padding: const EdgeInsets.all(16),
                        itemCount: processes.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, i) {
                          final p = processes[i];
                          final latest = (p['latest'] ?? '-').toString();
                          final low = latest.toLowerCase();
                          final isPass = low == 'pass';
                          final isFail = low == 'fail';
                          final badgeBg = isPass
                              ? const Color(0xFFDCFCE7)
                              : isFail
                                  ? const Color(0xFFFEE2E2)
                                  : const Color(0xFFFEF3C7);
                          final badgeFg = isPass
                              ? const Color(0xFF15803D)
                              : isFail
                                  ? const Color(0xFFB91C1C)
                                  : const Color(0xFFB45309);
                          final symptom = (p['symptom'] ?? '').toString();
                          final station = (p['station'] ?? '').toString();

                          return Container(
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surfaceContainerLowest,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.65),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${p['process']} (${p['entries']} ครั้ง)',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: badgeBg,
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        latest,
                                        style: TextStyle(
                                          color: badgeFg,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  (p['sequence'] ?? '').toString(),
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (symptom.isNotEmpty || station.isNotEmpty) ...[
                                  const SizedBox(height: 5),
                                  Text(
                                    [
                                      if (symptom.isNotEmpty) 'อาการ: $symptom',
                                      if (station.isNotEmpty) 'Station: $station',
                                    ].join('  ·  '),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
