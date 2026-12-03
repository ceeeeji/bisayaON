@TestOn('browser')
library;

import 'package:bdr_wbts/widgets/otp_code_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'OTP accepts a pasted code with a leading zero on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(320, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var submitted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                child: OtpCodeField(
                  controller: controller,
                  enabled: true,
                  onSubmitted: () => submitted = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '012345');
      await tester.pump();
      expect(controller.text, '012345');
      expect(find.text('0'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      expect(submitted, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
