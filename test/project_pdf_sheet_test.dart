import 'dart:async';

import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/services/project_pdf_service.dart';
import 'package:digital_munshi/views/projects_views/components/share_project_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Pdf extends ProjectPdfService {
  final calls = <bool>[];
  var answer = Completer<Uri?>();

  @override
  Future<Uri?> download(ProjectModel project, {required bool includeSecrets}) {
    calls.add(includeSecrets);
    return answer.future;
  }
}

void main() {
  late _Pdf pdf;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    pdf = _Pdf();
    final project = ProjectModel.fromMap({'id': 'p1', 'appName': 'My App'});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [projectPdfServiceProvider.overrideWithValue(pdf)],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showShareProjectSheet(context, project),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('downloads with the chosen setting, then closes', (tester) async {
    await open(tester);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DOWNLOAD PDF'));
    await tester.pump();
    expect(pdf.calls, [false]);
    // One at a time.
    await tester.tap(find.text('SHARE PDF'));
    await tester.tap(find.text('PREPARING PDF…'));
    expect(pdf.calls, [false]);

    pdf.answer.complete(Uri.parse('content://x/1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('PROJECT PDF'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('stays open when saving is cancelled', (tester) async {
    await open(tester);
    await tester.tap(find.text('DOWNLOAD PDF'));
    pdf.answer.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('DOWNLOAD PDF'), findsOneWidget);
    expect(find.text('SHARE PDF'), findsOneWidget);
  });
}
