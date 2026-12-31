import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../chat.dart';
import '../engine.dart';
import '../md.dart';
import '../models.dart';
import '../new_tools.dart';
import '../image_sheet.dart';
import '../image_viewer.dart';
import '../drawer_swipe.dart';
import '../responsive.dart';
import '../state.dart';
import '../theme.dart';
import '../voice_overlay.dart';
import '../widgets.dart';

/// 批改 Tab 的根页面（任务首页）
class CorrectTab extends StatelessWidget {
  final AppState app;
  const CorrectTab(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // 订阅全局状态：位于应用页时批改模式/输入切换、提交结果即时刷新
    final app = AppScope.of(context);
    return _IdleView(app);
  }
}

/// 批改子页面：输入页 / 报告页 / 讲题页
/// 每个子页面都是 Navigator 里的一条独立路由，mode/view 由路由自身固定，
/// 这样转场过程中新旧两条路由各自渲染自己的内容，不会互相串页。
class CorrectSubPage extends StatelessWidget {
  final AppState app;
  final String mode; // single | exam
  final String view; // input | report | tutor
  final SingleReport? report;
  final ExamReport? examReport;

  const CorrectSubPage(
    this.app, {
    Key? key,
    required this.mode,
    required this.view,
    this.report,
    this.examReport,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (view == 'input') return _InputView(app);
    if (view == 'tutor') return _TutorView(app);
    if (view == 'report') {
      if (mode == 'single') {
        final r = report ?? app.single.report;
        return r == null ? _IdleView(app) : _SingleReportView(app, report: r);
      }
      final r = examReport ?? app.exam.report;
      return r == null ? _IdleView(app) : _ExamReportView(app, report: r);
    }
    return _IdleView(app);
  }
}

/* ============================================================
 * 1.1 任务首页
 * ============================================================ */
class _IdleView extends StatelessWidget {
  final AppState app;
  const _IdleView(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaxWidthFrame(
      maxWidth: kPageMaxWidth,
      child: Column(
        children: [
          // 与「每日」页一致：顶部分段控件固定宽度、水平居中
          SizedBox(height: 56, child: Center(child: _subSwitch())),
          Expanded(child: _InputView(app, embedded: true)),
        ],
      ),
    );
  }

  Widget _subSwitch() {
    final accent = app.accent;
    const opts = [MapEntry('单题批改', 'single'), MapEntry('整卷批改', 'exam')];
    final idx = app.correctMode == 'exam' ? 1 : 0;
    return Container(
      key: const ValueKey('correct-sub-switch'),
      width: 240,
      height: 36,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: C.fill2,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: ButtonStrip.kAnim,
            curve: Curves.easeOutCubic,
            alignment: idx == 0 ? Alignment.centerLeft : Alignment.centerRight,
            child: Container(
              width: 117,
              height: 30,
              decoration: BoxDecoration(
                color: accent.hex,
                borderRadius: BorderRadius.circular(15),
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final o in opts)
                Semantics(
                  button: true,
                  selected: o.value == app.correctMode,
                  label: o.key,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (o.value == app.correctMode) return;
                      app.correctMode = o.value;
                      app.touch();
                    },
                    child: SizedBox(
                      width: 117,
                      height: 30,
                      child: Center(
                        child: Text(
                          o.key,
                          style: ts(
                            13.5,
                            w: FontWeight.w700,
                            color: o.value == app.correctMode
                                ? accent.ink
                                : C.text2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/* ============================================================
 * 1.2 批改输入页
 * ============================================================ */
class _InputView extends StatefulWidget {
  final AppState app;

  /// 嵌入首页分段下方：省去 MHead / 模式胶囊，只保留表单与提交按钮
  final bool embedded;
  const _InputView(this.app, {Key? key, this.embedded = false})
    : super(key: key);

  @override
  State<_InputView> createState() => _InputViewState();
}

class _InputViewState extends State<_InputView> {
  final _q = ImeTextController();
  final _a = ImeTextController();
  final _r = ImeTextController();
  final _ea = ImeTextController();
  final _er = ImeTextController();
  bool _inited = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!_inited) {
      _inited = true;
      _q.text = app.single.form.question;
      _a.text = app.single.form.answer;
      _r.text = app.single.form.rubric;
      _ea.text = app.exam.form.answers;
      _er.text = app.exam.form.rubric;
      _q.addListener(() {
        if (app.single.form.question != _q.text) {
          app.single.form.question = _q.text;
          app.saveDraftSoon();
        }
      });
      _a.addListener(() {
        if (app.single.form.answer != _a.text) {
          app.single.form.answer = _a.text;
          app.saveDraftSoon();
        }
      });
      _r.addListener(() {
        if (app.single.form.rubric != _r.text) {
          app.single.form.rubric = _r.text;
          app.saveDraftSoon();
        }
      });
      _ea.addListener(() {
        if (app.exam.form.answers != _ea.text) {
          app.exam.form.answers = _ea.text;
          app.saveDraftSoon();
        }
      });
      _er.addListener(() {
        if (app.exam.form.rubric != _er.text) {
          app.exam.form.rubric = _er.text;
          app.saveDraftSoon();
        }
      });
    } else {
      _sync(_q, app.single.form.question);
      _sync(_a, app.single.form.answer);
      _sync(_r, app.single.form.rubric);
      _sync(_ea, app.exam.form.answers);
      _sync(_er, app.exam.form.rubric);
    }
  }

  void _sync(TextEditingController c, String v) {
    if (c.text != v) {
      c.value = TextEditingValue(
        text: v,
        selection: TextSelection.collapsed(offset: v.length),
      );
    }
  }

  @override
  void dispose() {
    _q.dispose();
    _a.dispose();
    _r.dispose();
    _ea.dispose();
    _er.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final single = app.correctMode == 'single';

    final uploadRow = Row(
      children: [
        Expanded(
          child: _UploadTile(
            label: '题目照片',
            image: app.single.form.qImg,
            onPick: () => pickImageWithSheet(
              context,
              onPicked: (s) => app.pickSingleImage(true, source: s),
            ),
            onRemove: () {
              app.single.form.qImg = '';
              app.touch();
            },
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _UploadTile(
            label: '作答照片',
            image: app.single.form.aImg,
            onPick: () => pickImageWithSheet(
              context,
              onPicked: (s) => app.pickSingleImage(false, source: s),
            ),
            onRemove: () {
              app.single.form.aImg = '';
              app.touch();
            },
          ),
        ),
      ],
    );

    final questionField = Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FieldLabel('题目', badge: '必选'),
          MTextArea(
            controller: _q,
            hint: '也可在此输入题目…',
            minLines: 3,
            maxLines: 6,
          ),
        ],
      ),
    );

    final answerField = Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FieldLabel('你的作答', badge: '必选'),
          MTextArea(
            controller: _a,
            hint: '请输入解题过程，或上传作答照片…',
            minLines: 4,
            maxLines: 8,
          ),
        ],
      ),
    );

    final rubricField = Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FieldLabel('参考答案 / 评分细则', badge: '可选', optional: true),
          MTextArea(
            controller: _r,
            hint: '有评分细则时按细则给分，未填写则由 AI 自评…',
            minLines: 2,
            maxLines: 5,
          ),
          const HintText('填写后按评分细则给分；未填写时由 AI 自评并在报告中标注'),
        ],
      ),
    );

    final examAnswersField = Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FieldLabel('作答内容', badge: '必选'),
          MTextArea(
            controller: _ea,
            hint: '按题号填写各题作答，或在下方拍照上传整卷…',
            minLines: 7,
            maxLines: 14,
          ),
        ],
      ),
    );

    final examRubricField = Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FieldLabel('评分回执 / 评分标准', badge: '必选'),
          MTextArea(
            controller: _er,
            hint: '各题分值、评分细则，例如：1–2 单选各 5 分；4–5 解答各 15 分，按步骤给分…',
            minLines: 4,
            maxLines: 10,
          ),
          const HintText('先给出总分与各小题分数，再汇总成错因一览'),
        ],
      ),
    );

    final examImageGrid = Padding(
      padding: const EdgeInsets.only(bottom: 15),
      child: _ExamImageGrid(app),
    );

    final leftFields = single
        ? <Widget>[uploadRow, const SizedBox(height: 16), questionField]
        : <Widget>[examAnswersField, examImageGrid];
    final rightFields = single
        ? <Widget>[answerField, rubricField]
        : <Widget>[examRubricField];

    final form = Column(
      children: [
        if (!widget.embedded)
          MHead(
            left: RoundBtn(
              icon: LucideIcons.chevronLeft,
              tooltip: '返回',
              onTap: app.goBack,
            ),
            title: single ? '单题答疑' : '整卷批改',
            // 示例数据仅限演示模式
            right: app.demoMode
                ? TextBtn('填入示例', onTap: app.fillSampleForCurrent)
                : null,
          ),
        Expanded(
          child: DrawerSwipeArea(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                16,
                4,
                16,
                20 + BottomBarSpace.of(context),
              ),
              children: [
                if (widget.embedded)
                  if (app.demoMode)
                    Align(
                      alignment: Alignment.centerRight,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextBtn('填入示例', onTap: app.fillSampleForCurrent),
                      ),
                    )
                  else
                    const SizedBox.shrink()
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 16),
                      child: ChoicePill(
                        app.correctMode == 'single' ? '单题答疑' : '整卷批改',
                        fontSize: 16,
                        onTap: () async {
                          final v = await showChoiceSheet(
                            context,
                            title: '批改模式',
                            subtitle: '选择单题批改或整卷批改',
                            options: const [
                              MapEntry('单题答疑', 'single'),
                              MapEntry('整卷批改', 'exam'),
                            ],
                            value: app.correctMode,
                          );
                          if (v != null && v != app.correctMode) {
                            app.setCorrectMode(v);
                          }
                        },
                      ),
                    ),
                  ),
                if (app.capability(single ? 'single' : 'exam') == 'llmOnly' ||
                    app.capability(single ? 'single' : 'exam') == 'noImage')
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: C.fill2,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: C.lineSoft),
                    ),
                    child: Row(
                      children: [
                        Icon(LucideIcons.info, size: 15, color: C.text3),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            app.demoMode
                                ? '${app.capabilityHint(single ? 'single' : 'exam')} · 演示模式将使用本地示例结果，不计入学习统计'
                                : '${app.capabilityHint(single ? 'single' : 'exam')} · 请先完成配置后再开始批改',
                            style: ts(11.5, color: C.text2),
                          ),
                        ),
                        TextBtn('去接入', onTap: app.openSettings),
                      ],
                    ),
                  ),
                if ((single ? app.single.requestError : app.exam.requestError)
                    .isNotEmpty)
                  InputErrorNote(
                    single ? app.single.requestError : app.exam.requestError,
                    title: '批改失败',
                    onDismiss: () {
                      if (single) {
                        app.single.requestError = '';
                      } else {
                        app.exam.requestError = '';
                      }
                      app.touch();
                    },
                  ),
                if ((single ? app.single.inputError : app.exam.inputError)
                    .isNotEmpty)
                  InputErrorNote(
                    single ? app.single.inputError : app.exam.inputError,
                    onDismiss: () {
                      if (single) {
                        app.single.inputError = '';
                      } else {
                        app.exam.inputError = '';
                      }
                      app.touch();
                    },
                  ),
                LayoutBuilder(
                  builder: (context, box) {
                    if (box.maxWidth < 800) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [...leftFields, ...rightFields],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: leftFields,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: rightFields,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          color: C.bg,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: CtaBtn(
                '开始批改',
                onTap: () {
                  FocusScope.of(context).unfocus();
                  if (app.correctMode == 'single') {
                    app.runSingle();
                  } else {
                    app.runExam();
                  }
                },
              ),
            ),
          ),
        ),
      ],
    );
    return widget.embedded
        ? form
        : MaxWidthFrame(maxWidth: kPageMaxWidth, child: form);
  }
}

class _UploadTile extends StatelessWidget {
  final String label;
  final String image;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  const _UploadTile({
    Key? key,
    required this.label,
    required this.image,
    required this.onPick,
    required this.onRemove,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final has = image.isNotEmpty;
    final bytes = has ? decodeDataUrl(image) : null;
    final filled = has && bytes != null;
    return Semantics(
      button: true,
      label: filled ? '查看$label' : '上传$label',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: filled
            ? () => showImageViewer(context, image, tag: label)
            : onPick,
        child: Container(
          height: 112,
          decoration: BoxDecoration(
            color: C.field,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: has ? C.hairline : C.line2),
          ),
          clipBehavior: Clip.antiAlias,
          child: filled
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    Semantics(
                      button: true,
                      label: '预览$label',
                      child: GestureDetector(
                        key: ValueKey('preview-$label'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            showImageViewer(context, image, tag: label),
                        child: DataImage(
                          image,
                          fit: BoxFit.cover,
                          cacheWidth: 360,
                        ),
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Semantics(
                        button: true,
                        label: '移除$label',
                        child: GestureDetector(
                          onTap: onRemove,
                          child: Container(
                            width: 22,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(
                              color: Color(0xA6000000),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              LucideIcons.x,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 6,
                      right: 6,
                      child: Semantics(
                        button: true,
                        label: '更换$label',
                        child: GestureDetector(
                          key: ValueKey('replace-$label'),
                          behavior: HitTestBehavior.opaque,
                          onTap: onPick,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xA6000000),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  LucideIcons.refreshCw,
                                  size: 12,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 4),
                                Text(
                                  '更换',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                    height: 1.2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(LucideIcons.camera, size: 22, color: C.text2),
                    const SizedBox(height: 4),
                    Text(
                      label,
                      style: ts(13, w: FontWeight.w600, color: C.body),
                    ),
                    const SizedBox(height: 2),
                    Text('拍照或从相册选择', style: ts(10.5, color: C.text3)),
                  ],
                ),
        ),
      ),
    );
  }
}

/// 整卷多页照片网格：最多 9 张，支持拍照/相册、预览、删除。
class _ExamImageGrid extends StatelessWidget {
  final AppState app;
  const _ExamImageGrid(this.app, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final imgs = app.exam.form.pageImages;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel('整卷照片', badge: '可选', optional: true),
        const SizedBox(height: 8),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (var i = 0; i < imgs.length; i++)
              SizedBox(
                width: 88,
                height: 88,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Semantics(
                      button: true,
                      label: '预览第 ${i + 1} 页',
                      child: GestureDetector(
                        key: ValueKey('exam-page-$i'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => showImageViewer(
                          context,
                          imgs[i],
                          tag: '整卷第${i + 1}页',
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: DataImage(
                            imgs[i],
                            width: 88,
                            height: 88,
                            fit: BoxFit.cover,
                            cacheWidth: 264,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: -5,
                      top: -5,
                      child: GestureDetector(
                        onTap: () {
                          app.exam.form.pageImages.removeAt(i);
                          app.touch();
                        },
                        child: Container(
                          width: 20,
                          height: 20,
                          alignment: Alignment.center,
                          decoration: const BoxDecoration(
                            color: Color(0xA6000000),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            LucideIcons.x,
                            size: 13,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (imgs.length < 9)
              Semantics(
                button: true,
                label: '添加整卷照片',
                child: GestureDetector(
                  key: const ValueKey('exam-add-page'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => pickImageWithSheet(
                    context,
                    onPicked: (s) => app.pickExamImages(source: s),
                  ),
                  child: Container(
                    width: 88,
                    height: 88,
                    decoration: BoxDecoration(
                      color: C.field,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: C.line2),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.camera, size: 20, color: C.text2),
                        const SizedBox(height: 4),
                        Text('添加照片', style: ts(11, color: C.text2)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        HintText('可拍摄整卷各页，AI 将识别题目与作答，最多 9 张'),
        const SizedBox(height: 12),
      ],
    );
  }
}

/* ============================================================
 * 1.3 单题报告
 * ============================================================ */
class _SingleReportView extends StatelessWidget {
  final AppState app;
  final SingleReport? report;
  const _SingleReportView(this.app, {Key? key, this.report}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = report ?? app.single.report!;
    final accent = app.accent;
    return MaxWidthFrame(
      maxWidth: kPageMaxWidth,
      child: Column(
        children: [
          MHead(
            left: RoundBtn(
              icon: LucideIcons.chevronLeft,
              tooltip: '返回',
              onTap: app.goBack,
            ),
            title: '批改报告',
            right: TextBtn('重新批改', onTap: app.resetCurrent),
          ),
          Expanded(
            child: DrawerSwipeArea(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  4,
                  16,
                  20 + BottomBarSpace.of(context),
                ),
                children: [
                  if (r.offline) DemoBanner(msg: r.offlineMsg, app: app),
                  LayoutBuilder(
                    builder: (context, box) {
                      final left = <Widget>[
                        CardBox(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  r.usesVerdict
                                      ? VerdictRing(label: r.gradeLabel)
                                      : ScoreRing(
                                          score: r.score,
                                          fullScore: r.fullScore,
                                        ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        BadgeTag(
                                          r.usesVerdict
                                              ? '无评分细则 · 三档判定'
                                              : '按评分细则给分',
                                          tone: r.usesVerdict
                                              ? 'amber'
                                              : 'green',
                                        ),
                                        const SizedBox(height: 10),
                                        Text(
                                          '考查知识点',
                                          style: ts(11, color: C.text4),
                                        ),
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: r.knowledge
                                              .map((k) => ChipTag(k))
                                              .toList(),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Container(height: 1, color: C.line),
                              const SizedBox(height: 14),
                              MdText(
                                r.comment,
                                size: 13.5,
                                color: C.soft,
                                height: 1.75,
                                dense: true,
                              ),
                              if (r.offline) OfflineNote(r.offlineMsg),
                            ],
                          ),
                        ),
                        if (r.errors.isNotEmpty)
                          CardBox(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                BlockHead('错因分析', '${r.errors.length} 处问题'),
                                for (var i = 0; i < r.errors.length; i++)
                                  Container(
                                    padding: EdgeInsets.only(
                                      top: i == 0 ? 0 : 11,
                                      bottom: i == r.errors.length - 1 ? 0 : 11,
                                    ),
                                    decoration: i == 0
                                        ? null
                                        : BoxDecoration(
                                            border: Border(
                                              top: BorderSide(color: C.line),
                                            ),
                                          ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          width: 21,
                                          height: 21,
                                          margin: const EdgeInsets.only(top: 2),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: C.fill2,
                                            shape: BoxShape.circle,
                                          ),
                                          child: Text(
                                            '${i + 1}',
                                            style: ts(
                                              11,
                                              w: FontWeight.w700,
                                              color: C.soft,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 11),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              MdText(
                                                r.errors[i].title,
                                                size: 13.5,
                                                weight: FontWeight.w600,
                                                color: C.text,
                                                height: 1.5,
                                                dense: true,
                                              ),
                                              const SizedBox(height: 4),
                                              MdText(
                                                r.errors[i].detail,
                                                size: 12.5,
                                                color: C.text2,
                                                height: 1.72,
                                                dense: true,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ];
                      final right = <Widget>[
                        CardBox(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              BlockHead(
                                '相似题 · 举一反三',
                                app.single.similarLoading
                                    ? '生成中…'
                                    : (r.similar.isEmpty
                                          ? null
                                          : (r.fromLLM ? 'AI 生成' : '知识库检索')),
                              ),
                              if (app.single.similarLoading)
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 16,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: C.fill,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          valueColor:
                                              AlwaysStoppedAnimation<Color>(
                                                accent.hex,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '正在生成相似题…',
                                        style: ts(12.5, color: C.text2),
                                      ),
                                    ],
                                  ),
                                )
                              else if (r.similar.isEmpty)
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 16,
                                  ),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: C.fill,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    '点击「举一反三」生成相似题',
                                    style: ts(12.5, color: C.text3),
                                  ),
                                )
                              else
                                for (var i = 0; i < r.similar.length; i++)
                                  Container(
                                    padding: EdgeInsets.only(
                                      top: i == 0 ? 0 : 11,
                                      bottom: i == r.similar.length - 1
                                          ? 0
                                          : 11,
                                    ),
                                    decoration: i == 0
                                        ? null
                                        : BoxDecoration(
                                            border: Border(
                                              top: BorderSide(color: C.line),
                                            ),
                                          ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        MdText(
                                          r.similar[i].stem,
                                          size: 13.5,
                                          color: C.body,
                                          height: 1.6,
                                          dense: true,
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Wrap(
                                                spacing: 6,
                                                runSpacing: 6,
                                                children: [
                                                  if (r
                                                      .similar[i]
                                                      .kp
                                                      .isNotEmpty)
                                                    ChipTag(r.similar[i].kp),
                                                  if (r
                                                      .similar[i]
                                                      .level
                                                      .isNotEmpty)
                                                    ChipTag(
                                                      r.similar[i].level,
                                                      amber: true,
                                                    ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Semantics(
                                              button: true,
                                              label: '练习相似题',
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.opaque,
                                                onTap: () =>
                                                    app.practiceSimilar(
                                                      r.similar[i],
                                                    ),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        vertical: 2,
                                                      ),
                                                  child: Text(
                                                    '练习此题',
                                                    style: ts(
                                                      12.5,
                                                      w: FontWeight.w600,
                                                      color: accent.hex,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                            ],
                          ),
                        ),
                        if (r.tips.isNotEmpty)
                          CardBox(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                BlockHead('Tips · 提分建议', null),
                                for (var i = 0; i < r.tips.length; i++)
                                  Padding(
                                    padding: EdgeInsets.only(
                                      bottom: i == r.tips.length - 1 ? 0 : 9,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 9,
                                          ),
                                          child: Container(
                                            width: 5,
                                            height: 5,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: accent.hex.withOpacity(
                                                0.75,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: MdText(
                                            r.tips[i],
                                            size: 13,
                                            color: C.soft,
                                            height: 1.72,
                                            dense: true,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ];
                      if (box.maxWidth < 860) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [...left, ...right],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: left,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: right,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  if (r.cards.isNotEmpty || r.plot != null || r.html.isNotEmpty)
                    _ReportVisuals(r.cards, r.plot, r.html, r.htmlTitle),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [C.bg.withOpacity(0), C.bg],
                stops: [0, 0.38],
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!r.offline && !r.rated)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            Text('是否已掌握此题？', style: ts(11.5, color: C.text3)),
                            const SizedBox(width: 10),
                            TextBtn(
                              '已掌握',
                              onTap: () => app.rateReport('mastered'),
                            ),
                            const SizedBox(width: 4),
                            TextBtn(
                              '需巩固',
                              onTap: () => app.rateReport('review'),
                            ),
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: _SimilarCta(
                            busy: app.single.similarLoading,
                            hasList: r.similar.isNotEmpty,
                            onTap: app.generateSimilar,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: CtaBtn('开始讲题', onTap: app.startTutor)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/* ============================================================
 * 1.3 整卷报告
 * ============================================================ */
class _ExamReportView extends StatelessWidget {
  final AppState app;
  final ExamReport? report;
  const _ExamReportView(this.app, {Key? key, this.report}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final r = report ?? app.exam.report!;
    final accent = app.accent;
    return MaxWidthFrame(
      maxWidth: kPageMaxWidth,
      child: Column(
        children: [
          MHead(
            left: RoundBtn(
              icon: LucideIcons.chevronLeft,
              tooltip: '返回',
              onTap: app.goBack,
            ),
            title: '整卷报告',
            right: TextBtn('重新批改', onTap: app.resetCurrent),
          ),
          Expanded(
            child: DrawerSwipeArea(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  4,
                  16,
                  20 + BottomBarSpace.of(context),
                ),
                children: [
                  if (r.offline) DemoBanner(msg: r.offlineMsg, app: app),
                  LayoutBuilder(
                    builder: (context, box) {
                      final scoreCard = CardBox(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [C.hero, C.card],
                          stops: [0, 0.55],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                BadgeTag('得分率 ${r.rate}%'),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    r.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ts(12, color: C.text2),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  fmtScoreShort(r.score),
                                  style: ts(
                                    42,
                                    w: FontWeight.w800,
                                    color: C.strong,
                                    h: 1.0,
                                    ls: -1,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: Text(
                                    '/ ${fmtScoreShort(r.fullScore)} 分',
                                    style: ts(13, color: C.text2),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: SizedBox(
                                height: 6,
                                child: Row(
                                  children: [
                                    Expanded(
                                      flex: (r.rate.clamp(0, 100) * 10 + 1),
                                      child: Container(color: accent.hex),
                                    ),
                                    Expanded(
                                      flex:
                                          ((100 - r.rate.clamp(0, 100)) * 10 +
                                          1),
                                      child: Container(color: C.fill2),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                _examStat('${r.count}', '总题数'),
                                _examStat(fmtScoreShort(r.score), '得分'),
                                _examStat(fmtScoreShort(r.lost), '失分'),
                                _examStat(r.weakModule, '最薄弱'),
                              ],
                            ),
                            if (r.offline) OfflineNote(r.offlineMsg),
                          ],
                        ),
                      );
                      final causesCard = CardBox(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            BlockHead('错因一览', '按扣分从高到低'),
                            for (var i = 0; i < r.causes.length; i++)
                              Container(
                                padding: EdgeInsets.only(
                                  top: i == 0 ? 0 : 12,
                                  bottom: i == r.causes.length - 1 ? 0 : 12,
                                ),
                                decoration: i == 0
                                    ? null
                                    : BoxDecoration(
                                        border: Border(
                                          top: BorderSide(color: C.line),
                                        ),
                                      ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Expanded(
                                          child: MdText(
                                            r.causes[i].name,
                                            size: 13.5,
                                            weight: FontWeight.w600,
                                            color: C.text,
                                            height: 1.4,
                                            dense: true,
                                          ),
                                        ),
                                        Text(
                                          '−${fmtScoreShort(r.causes[i].lose)} 分',
                                          style: ts(
                                            12,
                                            w: FontWeight.w600,
                                            color: C.redSoft,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(3),
                                      child: Container(
                                        height: 4,
                                        color: C.fill2,
                                        child: FractionallySizedBox(
                                          alignment: Alignment.centerLeft,
                                          widthFactor:
                                              (r.causes[i].lose / r.maxLose)
                                                  .clamp(0.0, 1.0)
                                                  .toDouble(),
                                          child: Container(
                                            color: r.causes[i].tone == 'warning'
                                                ? C.amber
                                                : C.red,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 7),
                                    MdText(
                                      r.causes[i].desc,
                                      size: 12,
                                      color: C.text2,
                                      height: 1.65,
                                      dense: true,
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      );
                      final rowsCard = CardBox(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            BlockHead('各小题分数', '共 ${r.count} 题'),
                            for (var i = 0; i < r.rows.length; i++)
                              _examRow(
                                r.rows[i],
                                i == 0,
                                i == r.rows.length - 1,
                              ),
                          ],
                        ),
                      );
                      final adviceCard = CardBox(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            BlockHead('下一步建议', null),
                            for (var i = 0; i < r.advices.length; i++)
                              Padding(
                                padding: EdgeInsets.only(
                                  bottom: i == r.advices.length - 1 ? 0 : 9,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(top: 9),
                                      child: Container(
                                        width: 5,
                                        height: 5,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: accent.hex.withOpacity(0.75),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: MdText(
                                        r.advices[i],
                                        size: 13,
                                        color: C.soft,
                                        height: 1.72,
                                        dense: true,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      );
                      final left = <Widget>[scoreCard, rowsCard];
                      final right = <Widget>[causesCard, adviceCard];
                      if (box.maxWidth < 860) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [...left, ...right],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: left,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: right,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  if (r.cards.isNotEmpty || r.plot != null || r.html.isNotEmpty)
                    _ReportVisuals(r.cards, r.plot, r.html, r.htmlTitle),
                ],
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [C.bg.withOpacity(0), C.bg],
                stops: [0, 0.38],
              ),
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: CtaBtn('去每日一题巩固薄弱点', onTap: app.practiceExamAdvice),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _examStat(String value, String label) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ts(15, w: FontWeight.w700, color: C.text),
          ),
          const SizedBox(height: 3),
          Text(label, style: ts(10.5, color: C.text4)),
        ],
      ),
    );
  }

  Widget _examRow(ExamRow row, bool first, bool last) {
    final Color gotColor = row.got == row.full
        ? app.accent.soft
        : (row.got == 0 ? C.redSoft : C.amberSoft);
    return Container(
      padding: EdgeInsets.only(top: first ? 0 : 11, bottom: last ? 0 : 11),
      decoration: first
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: C.line)),
            ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            margin: const EdgeInsets.only(top: 1),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: C.fill2,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              row.no,
              style: ts(12, w: FontWeight.w700, color: C.soft),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: RichText(
                        text: TextSpan(
                          children: [
                            TextSpan(
                              text: row.type,
                              style: ts(
                                13.5,
                                w: FontWeight.w600,
                                color: C.text,
                              ),
                            ),
                            TextSpan(
                              text: '   满分 ${fmtScoreShort(row.full)}',
                              style: ts(11, color: C.text4),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Text(
                      '${fmtScoreShort(row.got)} 分',
                      style: ts(13, w: FontWeight.w700, color: gotColor),
                    ),
                  ],
                ),
                if (row.reason != '—')
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: MdText(
                      row.reason,
                      size: 12,
                      color: C.text2,
                      height: 1.6,
                      dense: true,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/* ============================================================
 * 1.4 AI 讲题
 * ============================================================ */
class _TutorView extends StatefulWidget {
  final AppState app;
  const _TutorView(this.app, {Key? key}) : super(key: key);

  @override
  State<_TutorView> createState() => _TutorViewState();
}

class _TutorViewState extends State<_TutorView> {
  final _scroll = ScrollController();
  final _input = ImeTextController();
  bool _inited = false;
  int _sig = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (!_inited) {
      _inited = true;
      _input.addListener(() {
        if (app.single.input != _input.text) {
          app.single.input = _input.text;
          // 发送按钮的可用态随输入实时刷新，不等失焦
          if (mounted) setState(() {});
        }
      });
    }
    if (_input.text != app.single.input) {
      _input.value = TextEditingValue(
        text: app.single.input,
        selection: TextSelection.collapsed(offset: app.single.input.length),
      );
    }
    var s = app.single.chat.length * 7;
    for (final m in app.single.chat) {
      s +=
          m.text.length +
          m.reasoning.length +
          m.html.length +
          (m.typing ? 1 : 0);
    }
    if (app.single.summary != null) s += 1;
    if (s != _sig) {
      _sig = s;
      WidgetsBinding.instance.addPostFrameCallback((_) => _toBottom());
    }
  }

  void _toBottom() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    final chat = app.single.chat;
    final sum = app.single.summary;
    final listening = app.voice.active && app.voice.target == 'tutor';
    final canSend = app.single.input.trim().isNotEmpty;
    return MaxWidthFrame(
      maxWidth: kChatMaxWidth,
      child: Column(
        children: [
          MHead(
            left: RoundBtn(
              icon: LucideIcons.chevronLeft,
              tooltip: '返回报告',
              onTap: app.goBack,
            ),
            title: 'AI 讲题',
            right: TextBtn(
              sum != null ? '已结束' : (app.single.summarizing ? '生成中…' : '结束'),
              disabled: sum != null || app.single.summarizing,
              onTap: app.endSession,
            ),
          ),
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: C.card,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Text(
                  '讲解中',
                  style: ts(11, w: FontWeight.w600, color: accent.hex),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    app.currentQuestionText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ts(12.5, color: C.soft),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: DrawerSwipeArea(
              child: ListView(
                controller: _scroll,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  16,
                  6,
                  16,
                  14 + BottomBarSpace.of(context),
                ),
                children: [
                  for (var i = 0; i < chat.length; i++) _buildMsg(app, i),
                  if (sum != null) _summaryCard(app, sum),
                ],
              ),
            ),
          ),
          const AiDisclaimer(),
          SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.fromLTRB(
                16,
                4,
                16,
                6 + BottomBarSpace.of(context),
              ),
              itemCount: kQuickAsks.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) => Semantics(
                button: true,
                label: kQuickAsks[i],
                child: GestureDetector(
                  onTap: () => app.askTutor(kQuickAsks[i]),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    decoration: BoxDecoration(
                      color: C.fill,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: C.hairline),
                    ),
                    child: Text(kQuickAsks[i], style: ts(12.5, color: C.soft)),
                  ),
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            color: C.bg,
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
              decoration: BoxDecoration(
                color: C.composer,
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: C.line),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  HoldToTalk(app, 'tutor'),
                  Expanded(
                    child: PlainInput(
                      controller: _input,
                      hint: listening ? '正在听…' : '继续追问…',
                      // 输入内容变化立即重建，发送按钮灰/亮实时切换，不等失焦。
                      onChanged: (_) {
                        if (mounted) setState(() {});
                      },
                      onSubmitted: (_) => app.askTutor(),
                    ),
                  ),
                  if (app.single.thinking)
                    Semantics(
                      button: true,
                      label: '停止生成',
                      child: GestureDetector(
                        key: const ValueKey('tutor-stop'),
                        behavior: HitTestBehavior.opaque,
                        onTap: app.stopTutor,
                        child: Container(
                          width: 38,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: accent.hex,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            LucideIcons.square,
                            size: 14,
                            color: accent.ink,
                          ),
                        ),
                      ),
                    )
                  else
                    Semantics(
                      button: true,
                      enabled: canSend,
                      label: '发送',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: canSend ? () => app.askTutor() : null,
                        child: Container(
                          width: 38,
                          height: 38,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: canSend ? accent.hex : C.fill2,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            LucideIcons.arrowUp,
                            size: 20,
                            color: canSend ? accent.ink : C.text3,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMsg(AppState app, int i) {
    final m = app.single.chat[i];
    if (m.role == 'ai') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AiTextBlock(m, key: ObjectKey(m), showPlot: true, note: m.note),
            if (!m.typing &&
                !m.pending &&
                !m.reasoningActive &&
                !m.error &&
                m.text.trim().isNotEmpty &&
                i > 0)
              MsgOpsRow([
                MsgOp(LucideIcons.copy, () => app.copyMsg(m)),
                MsgOp(
                  LucideIcons.thumbsUp,
                  () => app.setMsgFeedback(m, 'up'),
                  on: m.feedback == 'up',
                ),
                MsgOp(
                  LucideIcons.thumbsDown,
                  () => app.setMsgFeedback(m, 'down'),
                  on: m.feedback == 'down',
                ),
              ], trailing: MsgCostChip(m)),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: UserBubble(m),
    );
  }

  Widget _summaryCard(AppState app, SessionSummary s) {
    final accent = app.accent;
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.a(0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '会话摘要',
                style: ts(14, w: FontWeight.w700, color: C.strong),
              ),
              const BadgeTag('已写入 Memory'),
            ],
          ),
          const SizedBox(height: 10),
          _sumRow('本次解决', s.solved),
          const SizedBox(height: 10),
          _sumRow('掌握判断', s.level),
          const SizedBox(height: 10),
          _sumRow('下一步', s.next),
          const SizedBox(height: 12),
          CtaBtn('前往每日一题查看推荐', ghost: true, onTap: app.goHomeAfterSession),
        ],
      ),
    );
  }

  Widget _sumRow(String label, String value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 56,
          child: Text(label, style: ts(12.5, color: C.text4)),
        ),
        Expanded(
          child: MdText(
            value,
            size: 12.5,
            color: C.soft,
            height: 1.6,
            dense: true,
          ),
        ),
      ],
    );
  }
}

/* ---------- 报告通用小块 ---------- */
/// 批改过程中 AI 调用展示类工具产生的富内容（卡片 / 函数图像 / HTML 演示）。
/// 复用答疑的 AiTextBlock 渲染，保证风格与交互（全屏查看、收藏）一致。
class _ReportVisuals extends StatelessWidget {
  final List<HtmlCard> cards;
  final String? plot;
  final String html;
  final String htmlTitle;
  const _ReportVisuals(
    this.cards,
    this.plot,
    this.html,
    this.htmlTitle, {
    Key? key,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final msg = ChatMsg(
      role: 'ai',
      cards: cards,
      plot: plot,
      html: html,
      htmlTitle: htmlTitle,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 14),
      child: AiTextBlock(msg, showPlot: true),
    );
  }
}

/// 报告页底部「举一反三」次要按钮：点击后按需生成相似题
class _SimilarCta extends StatelessWidget {
  final bool busy;
  final bool hasList;
  final VoidCallback onTap;
  const _SimilarCta({
    Key? key,
    required this.busy,
    required this.hasList,
    required this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final accent = AppScope.of(context).accent;
    return Semantics(
      button: true,
      label: '举一反三：生成相似题',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: Container(
          height: 50,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: accent.a(0.12),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: accent.a(0.45)),
          ),
          child: busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(accent.hex),
                  ),
                )
              : Text(
                  hasList ? '重新生成' : '举一反三',
                  style: ts(15, w: FontWeight.w700, color: accent.hex),
                ),
        ),
      ),
    );
  }
}

class BlockHead extends StatelessWidget {
  final String title;
  final String? sub;
  const BlockHead(this.title, this.sub, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: ts(15, w: FontWeight.w700, color: C.text),
          ),
          if (sub != null) Text(sub!, style: ts(11, color: C.text3)),
        ],
      ),
    );
  }
}

/// 离线示例的醒目提示卡：明确告知分数为演示内容，且不计入学习统计。
class DemoBanner extends StatelessWidget {
  final String msg;
  final AppState app;
  const DemoBanner({Key? key, required this.msg, required this.app})
    : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: C.fill2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.amber),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(LucideIcons.circleAlert, size: 18, color: C.amber),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '演示模式 · 示例结果不计入统计',
                  style: ts(13, w: FontWeight.w700, color: C.amber),
                ),
                const SizedBox(height: 4),
                Text(
                  '当前已在开发者选项中开启演示模式，本次分数与诊断均为本地示例内容，不会保存到历史、薄弱点或连续天数。',
                  style: ts(11.5, color: C.text2, h: 1.5),
                ),
                const SizedBox(height: 8),
                TextBtn('去接入 AI', onTap: app.openSettings),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class OfflineNote extends StatelessWidget {
  final String msg;
  const OfflineNote(this.msg, {Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0x1AF5A623),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        msg.isEmpty ? 'AI 服务暂不可用，已回退为本地示例结果。' : msg,
        style: ts(11.5, color: C.amberSoft, h: 1.5),
      ),
    );
  }
}
