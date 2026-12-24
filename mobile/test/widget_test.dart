import 'package:flutter_test/flutter_test.dart';

import 'package:scan_relay/main.dart';

void main() {
  testWidgets('PairPage 首屏正常渲染', (WidgetTester tester) async {
    await tester.pumpWidget(const ScanRelayApp());
    await tester.pump();

    expect(find.text('Scan-Relay'), findsOneWidget);
    expect(find.text('开始扫描配对码'), findsOneWidget);
  });
}
