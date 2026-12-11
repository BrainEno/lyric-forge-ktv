import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/models/lyric_review_queue.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/lyric_review_strings.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/services/lyric_review_decision_service.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/services/lyric_review_priority_service.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/widgets/lyric_editor_review_controls.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/widgets/lyric_editor_toolbar.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/widgets/lyric_list_pane.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/widgets/lyric_review_row.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/lyric_document.dart';

/// The review group the editor would pass for [document].
LyricReviewControls reviewFor(
  LyricDocument document, {
  LyricReviewFilter filter = LyricReviewFilter.all,
  Map<int, LyricReviewPriority> priorities = const {},
  int? selectedLine,
  bool followPlayback = false,
  ValueChanged<LyricReviewFilter>? onFilterChanged,
  ValueChanged<int>? onSelectLine,
}) {
  final count = document.lines.length;
  return LyricReviewControls(
    queue: LyricReviewQueue(
      items: priorities.values.toList(),
      lowConfidenceIndices: const {},
      totalLines: count,
      scoredLines: count,
      reviewedLines: 0,
      confidenceThreshold: 70,
    ),
    priorityByIndex: priorities,
    filter: filter,
    selectedLineIndex: selectedLine,
    followPlayback: followPlayback,
    onFilterChanged: onFilterChanged ?? (_) {},
    onFollowPlaybackChanged: (_) {},
    onSelectLine: onSelectLine ?? (_) {},
    onDecision: (_, _) {},
  );
}

void main() {
  late List<int> selected;

  setUp(() => selected = <int>[]);

  Widget host({
    required LyricDocument document,
    required List<int> visibleIndices,
    LyricReviewFilter filter = LyricReviewFilter.all,
    Map<int, LyricReviewPriority> priorities = const {},
    Map<String, dynamic>? candidate,
    Size? viewport,
    VoidCallback? onShowAllLines,
    int? selectedLine,
    ValueChanged<int>? onPreviewLine,
  }) {
    return MaterialApp(
      builder: viewport == null
          ? null
          : (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(size: viewport),
              child: child!,
            ),
      home: Scaffold(
        body: SizedBox(
          height: 600,
          child: LyricListPane(
            document: document,
            visibleIndices: visibleIndices,
            review: reviewFor(
              document,
              filter: filter,
              priorities: priorities,
              selectedLine: selectedLine,
              onFilterChanged: (value) {
                if (value == LyricReviewFilter.all) onShowAllLines?.call();
              },
            ),
            activeAuditionLineIndex: null,
            auditionPlaying: false,
            currentPlaybackLine: null,
            focusRequestId: 0,
            focusLineIndex: null,
            fallbackCandidateFor: (_) => candidate,
            onPreviewLine: onPreviewLine,
            onInsertedLineFocus: (_) {},
            onSelectLine: selected.add,
            onUpdateLine: (_, _) {},
            onDeleteLine: (_) {},
          ),
        ),
      ),
    );
  }

  testWidgets('按 visibleIndices 渲染歌词行', (tester) async {
    await tester.pumpWidget(
      host(document: _document(3), visibleIndices: [0, 1, 2]),
    );

    expect(find.text('第 1 行'), findsOneWidget);
    expect(find.text('第 2 行'), findsOneWidget);
    expect(find.text('第 3 行'), findsOneWidget);
  });

  testWidgets('行左侧试听键在 onPreviewLine 存在时渲染', (tester) async {
    await tester.pumpWidget(
      host(
        document: _document(3),
        visibleIndices: [0, 1, 2],
        onPreviewLine: (_) {},
      ),
    );

    expect(
      find.descendant(
        of: find.byType(LyricReviewRow),
        matching: find.byTooltip(LyricReviewStrings.auditionPlayTooltip),
      ),
      findsNWidgets(3),
    );
  });

  testWidgets('行左侧试听键把点击交给 onPreviewLine', (tester) async {
    final previews = <int>[];
    await tester.pumpWidget(
      host(
        document: _document(3),
        visibleIndices: [0, 1, 2],
        onPreviewLine: previews.add,
      ),
    );

    final button = find.descendant(
      of: find.byType(LyricReviewRow).first,
      matching: find.byTooltip(LyricReviewStrings.auditionPlayTooltip),
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
    // Let the row double-tap recognizer's timer expire before teardown.
    await tester.pump(const Duration(seconds: 1));

    expect(previews, [0]);
  });

  testWidgets('review priority tooltip maps stable reason codes to UI labels', (
    tester,
  ) async {
    final priority = LyricReviewPriority(
      lineIndex: 0,
      score: 60,
      reasons: const [
        LyricReviewPriorityReason(LyricReviewPriorityReasonCode.emptyLyrics),
      ],
    );

    await tester.pumpWidget(
      host(
        document: _document(1),
        visibleIndices: const [0],
        priorities: {0: priority},
      ),
    );

    expect(find.byTooltip('必看 · 优先级 60\n歌词为空'), findsOneWidget);
  });

  testWidgets('100 confidence does not hide unreviewed engine evidence', (
    tester,
  ) async {
    final document = _document(1);
    const candidate = {'primaryText': 'first', 'alternativeText': 'second'};
    await tester.pumpWidget(
      host(document: document, visibleIndices: [0], candidate: candidate),
    );
    expect(find.text('双引擎'), findsOneWidget);

    const decisions = LyricReviewDecisionService();
    final reviewed = decisions.setReviewed(document, 0, reviewed: true);
    await tester.pumpWidget(
      host(document: reviewed, visibleIndices: [0], candidate: candidate),
    );
    expect(find.text('双引擎'), findsNothing);
    expect(find.text('已复核'), findsOneWidget);
  });

  testWidgets(
    'candidate summary distinguishes global and filtered highlights on compact and wide layouts',
    (tester) async {
      final base = _document(30);
      final document = base.copyWith(
        metadata: {
          'fallbackHighlightLimit': 3,
          'fallbackCandidates': [
            for (var i = 0; i < 30; i++)
              {'lineIndex': i, 'alternativeText': 'alternative $i'},
          ],
        },
      );
      const decisions = LyricReviewDecisionService();
      final reviewed = decisions.setReviewed(document, 0, reviewed: true);
      for (final size in [const Size(390, 844), const Size(1200, 768)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          host(
            document: reviewed,
            visibleIndices: [0, 1, 2, 4],
            candidate: const {'alternativeText': 'alternative'},
            viewport: size,
          ),
        );
        expect(
          find.textContaining(
            '已保存候选 30 行 · 未复核 29 行 · 重点标记 3 行（当前筛选 2 行） · 其余未复核 26 行',
          ),
          findsOneWidget,
        );
        final rows = tester
            .widgetList<LyricReviewRow>(find.byType(LyricReviewRow))
            .toList();
        expect(
          rows.singleWhere((row) => row.index == 1).fallbackCandidate,
          isNotNull,
        );
        expect(
          rows.singleWhere((row) => row.index == 2).fallbackCandidate,
          isNotNull,
        );
        expect(
          rows.singleWhere((row) => row.index == 4).fallbackCandidate,
          isNull,
        );
        expect(find.text(size.width < 600 ? '双擎' : '双引擎'), findsNWidgets(2));
        expect(
          (reviewed.metadata['fallbackCandidates'] as List),
          hasLength(30),
        );
        await tester.enterText(find.byType(TextField), 'not found');
        await tester.pump();
        expect(find.textContaining('当前筛选 0 行'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      }
      await tester.binding.setSurfaceSize(null);
    },
  );

  testWidgets('legacy candidates without a limit remain visible', (
    tester,
  ) async {
    final document = _document(2).copyWith(
      metadata: {
        'fallbackCandidates': [
          {'lineIndex': 0},
          {'lineIndex': 1},
        ],
      },
    );
    await tester.pumpWidget(
      host(
        document: document,
        visibleIndices: [0, 1],
        candidate: const {'alternativeText': 'other'},
      ),
    );
    expect(
      find.textContaining('已保存候选 2 行 · 未复核 2 行 · 重点标记 2 行'),
      findsOneWidget,
    );
    expect(find.text('双引擎'), findsNWidgets(2));
    await tester.pumpWidget(host(document: document, visibleIndices: []));
    expect(find.textContaining('当前筛选 0 行'), findsOneWidget);
  });

  testWidgets('点击行会请求选中该行', (tester) async {
    await tester.pumpWidget(
      host(document: _document(3), visibleIndices: [0, 1, 2]),
    );

    await tester.tap(find.text('第 2 行'));
    // The row also handles double-tap and long-press, so a single tap only
    // resolves after the double-tap timeout.
    await tester.pump(const Duration(milliseconds: 400));

    expect(selected, <int>[1]);
  });

  testWidgets('筛选后没有待复核行时说明复核已完成', (tester) async {
    await tester.pumpWidget(
      host(
        document: _document(3),
        visibleIndices: const [],
        filter: LyricReviewFilter.suggested,
      ),
    );

    expect(find.text('暂未发现明显风险行'), findsOneWidget);
  });

  testWidgets('没有可见行但不是复核筛选时给出筛选空状态', (tester) async {
    await tester.pumpWidget(
      host(document: _document(3), visibleIndices: const []),
    );

    expect(find.text('当前筛选下没有待处理歌词'), findsOneWidget);
    // Every line is already shown, so there is nothing to go back to.
    expect(find.text('显示全部歌词'), findsNothing);
  });

  testWidgets('复核队列清空时也提供回到全部歌词', (tester) async {
    var showAll = 0;
    await tester.pumpWidget(
      host(
        document: _document(3),
        visibleIndices: const [],
        filter: LyricReviewFilter.suggested,
        onShowAllLines: () => showAll++,
      ),
    );

    expect(find.text('暂未发现明显风险行'), findsOneWidget);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.check_circle_outline_rounded)).size,
      56,
    );
    await tester.tap(find.text('显示全部歌词'));
    expect(showAll, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('超过 8 行时提供搜索框，可过滤到匹配行', (tester) async {
    final document = _document(
      10,
      texts: [
        for (var index = 0; index < 10; index++)
          index == 7 ? '唯一的一段副歌' : '普通第 $index 行',
      ],
    );
    await tester.pumpWidget(
      host(
        document: document,
        visibleIndices: List<int>.generate(10, (i) => i),
      ),
    );

    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), '副歌');
    await tester.pump();

    expect(find.text('唯一的一段副歌'), findsOneWidget);
    expect(find.text('普通第 0 行'), findsNothing);
  });
}

LyricDocument _document(int count, {List<String>? texts}) {
  return LyricDocument(
    language: 'zh',
    lines: [
      for (var index = 0; index < count; index++)
        LyricLine(
          id: 'line-$index',
          text: texts?[index] ?? '第 ${index + 1} 行',
          startTime: Duration(milliseconds: index * 4000),
          endTime: Duration(milliseconds: index * 4000 + 3000),
        ),
    ],
  );
}
