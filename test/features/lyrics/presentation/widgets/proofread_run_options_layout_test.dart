import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/proofreading/proofread_strategy_selector.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/widgets/lyric_proofread_dialog.dart';

/// Layout regressions for the proofread strategy dialog (#416). The ASR-first
/// option set, with its extra checkbox and multiline input, must not overflow
/// on small viewports or at large text scale, and the actions must stay on
/// screen and work.
void main() {
  for (final (size, scale) in <(Size, double)>[
    (const Size(320, 568), 2.0),
    (const Size(800, 480), 2.0),
    (const Size(320, 568), 1.0),
  ]) {
    testWidgets(
      'strategy dialog fits ${size.width.toInt()}x${size.height.toInt()} '
      'at ${scale}x text and keeps actions reachable',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        ProofreadRunOptions? result;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () async {
                    result = await showProofreadRunOptionsDialog(context);
                  },
                  child: const Text('open strategy'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open strategy'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('识别结果优先'));
        await tester.tap(find.text('识别结果优先'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final screen = Offset.zero & size;
        final cancel = tester.getRect(find.text('取消'));
        final confirm = tester.getRect(find.text('继续'));
        expect(screen.contains(cancel.center), isTrue);
        expect(screen.contains(confirm.center), isTrue);

        await tester.tap(find.text('继续'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(result, isNotNull);
        expect(result!.strategy, LyricSourceStrategy.asrFirst);
      },
    );
  }
}
