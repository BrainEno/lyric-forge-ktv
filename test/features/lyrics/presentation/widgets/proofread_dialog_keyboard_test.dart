import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/proofreading/proofread_strategy_selector.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/widgets/lyric_proofread_dialog.dart';

// Keyboard-only use of the proofread strategy dialog (#416). Focus is checked
// through the control that owns the focused node, so these tests do not
// depend on the traversal order between unrelated controls.
void main() {
  testWidgets('keyboard selects a strategy and continues with it', (
    tester,
  ) async {
    ProofreadRunOptions? result;
    await _openDialog(tester, (value) => result = value);

    await _tabUntil(tester, () => _focusedLabel() == '识别结果优先');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(ChoiceChip, '识别结果优先');
    expect(tester.widget<ChoiceChip>(chip).selected, isTrue);

    await _tabUntil(tester, () => _focusedLabel() == '继续');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(result, isNotNull);
    expect(result!.strategy, LyricSourceStrategy.asrFirst);
  });

  testWidgets('keyboard cancel closes the dialog without options', (
    tester,
  ) async {
    ProofreadRunOptions? result;
    var closed = false;
    await _openDialog(tester, (value) {
      result = value;
      closed = true;
    });

    await _tabUntil(tester, () => _focusedLabel() == '取消');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(closed, isTrue);
    expect(result, isNull);
    expect(find.text('歌词智能校对'), findsNothing);
  });

  testWidgets('space toggles the forced-alignment option from the keyboard', (
    tester,
  ) async {
    const key = ValueKey('forced_alignment_review_toggle');
    await _openDialog(tester, (_) {});

    await _tabUntil(
      tester,
      () => _focusedAncestor<CheckboxListTile>()?.key == key,
    );
    final checkbox = find.byKey(key);
    final before = tester.widget<CheckboxListTile>(checkbox).value ?? false;

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(tester.widget<CheckboxListTile>(checkbox).value, !before);
  });

  testWidgets('the second transcript field is reachable by keyboard', (
    tester,
  ) async {
    const key = ValueKey('secondary_asr_transcript_input');
    await _openDialog(tester, (_) {});

    await _tabUntil(tester, () => _focusedAncestor<TextField>()?.key == key);

    expect(tester.widget<TextField>(find.byKey(key)).enabled, isTrue);
  });
}

Future<void> _openDialog(
  WidgetTester tester,
  void Function(ProofreadRunOptions?) onResult,
) async {
  tester.view.physicalSize = const Size(800, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              onResult(await showProofreadRunOptionsDialog(context));
            },
            child: const Text('open strategy'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open strategy'));
  await tester.pumpAndSettle();
}

/// Moves focus with Tab until [reached] is true, failing after a fixed budget
/// so a broken focus order reports a clear error instead of hanging.
Future<void> _tabUntil(WidgetTester tester, bool Function() reached) async {
  for (var press = 0; press < 40; press++) {
    if (reached()) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  fail('keyboard focus did not reach the expected control');
}

T? _focusedAncestor<T extends Widget>() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context?.findAncestorWidgetOfExactType<T>();
}

/// The visible label of the focused chip or button, or null.
String? _focusedLabel() {
  final chip = _focusedAncestor<ChoiceChip>();
  if (chip != null) return _textOf(chip.label);
  final textButton = _focusedAncestor<TextButton>();
  if (textButton != null) return _textOf(textButton.child);
  final filled = _focusedAncestor<FilledButton>();
  if (filled != null) return _textOf(filled.child);
  return null;
}

String? _textOf(Widget? widget) => widget is Text ? widget.data : null;
