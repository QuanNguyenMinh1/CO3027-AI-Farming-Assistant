import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/main.dart';

void main() {
  testWidgets('Khởi tạo giao diện Nông Trợ AI', (WidgetTester tester) async {
    await tester.pumpWidget(const NongTroAIApp());
    expect(find.text('Nông Trợ AI'), findsOneWidget);
  });
}