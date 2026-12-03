import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:traceflow_mobile/main.dart';

void main() {
  testWidgets('TraceFlow Mobile renders 5 navigation tabs including Auto', (tester) async {
    SharedPreferences.setMockInitialValues({
      'tf_server_url': 'http://127.0.0.1:1',
    });
    await tester.pumpWidget(const TraceFlowMobileApp());
    await tester.pump();

    expect(find.text('TraceFlow Mobile'), findsOneWidget);
    expect(find.text('สแกน'), findsOneWidget);
    expect(find.text('ค้นหา'), findsOneWidget);
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('ผลลัพธ์'), findsOneWidget);
    expect(find.text('ตั้งค่า'), findsOneWidget);
  });
}
