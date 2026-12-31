import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/web/widgets/keep_typing.dart';

void main() {
  late TextEditingController text;
  late FocusNode password;

  Future<void> open(WidgetTester tester) async {
    text = TextEditingController(text: 'abc');
    password = FocusNode();
    addTearDown(text.dispose);
    addTearDown(password.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (_, child) => KeepTyping(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              const TextField(),
              TextField(controller: text, focusNode: password),
            ],
          ),
        ),
      ),
    );
  }

  /// As the browser does it: the field is let go first.
  Future<void> leave(WidgetTester tester) async {
    tester.testTextInput.closeConnection();
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> comeBack(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('continues where it was', (tester) async {
    await open(tester);
    await tester.showKeyboard(find.byType(TextField).last);
    text.selection = const TextSelection.collapsed(offset: 2);
    for (var i = 0; i < 2; i++) {
      await leave(tester);
      expect(password.hasFocus, isFalse);
      await comeBack(tester);
      expect(password.hasFocus, isTrue);
      expect(tester.testTextInput.hasAnyClients, isTrue);
      expect(text.selection, const TextSelection.collapsed(offset: 2));
    }
  });

  testWidgets('a field left before the tab was stays left', (tester) async {
    await open(tester);
    await tester.showKeyboard(find.byType(TextField).last);
    password.unfocus();
    await tester.pump(const Duration(seconds: 1));
    await leave(tester);
    await comeBack(tester);
    expect(password.hasFocus, isFalse);
  });
}
