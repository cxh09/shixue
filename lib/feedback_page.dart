import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'state.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

/// 「帮助与反馈 → 反馈与建议」新页面：
/// 支持填写文字、选择快捷标签、添加图片；提交后只在本页给出感谢状态（不真正上传）。
class FeedbackSheet extends StatefulWidget {
  final AppState app;
  const FeedbackSheet(this.app, {Key? key}) : super(key: key);

  @override
  State<FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<FeedbackSheet> {
  final TextEditingController _text = ImeTextController();
  final List<String> _images = <String>[];
  bool _submitting = false;
  bool _done = false;
  Timer? _timer;

  static const List<String> _quickTags = ['卡顿', '批改不准', '闪退', '功能建议', '界面样式'];
  static const int _maxImages = 6;

  @override
  void dispose() {
    _timer?.cancel();
    _text.dispose();
    super.dispose();
  }

  bool get _canSubmit => _text.text.trim().isNotEmpty || _images.isNotEmpty;

  void _tapTag(String tag) {
    final cur = _text.text.trim();
    if (!cur.contains(tag)) {
      _text.text = cur.isEmpty ? tag : '$cur，$tag';
      _text.selection = TextSelection.collapsed(offset: _text.text.length);
    }
    setState(() {});
  }

  Future<void> _addImages() async {
    final app = AppScope.read(context);
    if (_images.length >= _maxImages) {
      app.tip('最多添加 $_maxImages 张图片', 'warning');
      return;
    }
    try {
      final list = await AppStore.pickMultiImages();
      if (!mounted || list.isEmpty) return;
      setState(() {
        for (final d in list) {
          if (_images.length >= _maxImages) break;
          _images.add(d);
        }
      });
    } catch (_) {
      if (mounted) app.tip('图片读取失败', 'warning');
    }
  }

  void _submit() {
    if (!_canSubmit || _submitting) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final app = AppScope.read(context);
    setState(() => _submitting = true);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 480), () {
      if (!mounted) return;
      app.tip('反馈已提交，感谢你的反馈', 'success');
      setState(() {
        _submitting = false;
        _done = true;
      });
    });
  }

  void _reset() {
    _text.clear();
    _images.clear();
    setState(() {
      _done = false;
      _submitting = false;
    });
  }

  Widget _doneCard() {
    final accent = AppScope.read(context).accent;
    return CardBox(
      key: const ValueKey('feedback-done'),
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent.a(0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(LucideIcons.circleCheck, size: 28, color: accent.hex),
          ),
          const SizedBox(height: 14),
          Text(
            '感谢你的反馈',
            style: ts(17, w: FontWeight.w800, color: C.strong),
          ),
          const SizedBox(height: 8),
          Text(
            '我们已收到你的反馈与建议，会在后续版本中认真评估和改进。',
            textAlign: TextAlign.center,
            style: ts(12.5, color: C.text2, h: 1.65),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: CtaBtn(
              '再写一条',
              ghost: true,
              key: const ValueKey('feedback-again'),
              onTap: _reset,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final accent = app.accent;
    if (_done) return _doneCard();
    return CardBox(
      key: const ValueKey('feedback-card'),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('反馈与建议', style: ts(16, w: FontWeight.w700, color: C.strong)),
          const SizedBox(height: 5),
          Text(
            '描述你遇到的问题、操作步骤或希望改进的地方，也可以附上截图。',
            style: ts(12, color: C.text3, h: 1.5),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in _quickTags)
                GestureDetector(
                  key: ValueKey('feedback-tag-$tag'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _tapTag(tag),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: accent.a(0.10),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Text(
                      tag,
                      style: ts(11.5, w: FontWeight.w600, color: accent.hex),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          MTextArea(
            key: const ValueKey('feedback-input'),
            controller: _text,
            hint: '请描述你遇到的问题、操作步骤或希望改进的地方…',
            minLines: 4,
            maxLines: 8,
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Text(
            '图片（最多 $_maxImages 张）',
            style: ts(12, w: FontWeight.w600, color: C.text2),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _images.length; i++)
                _FeedbackThumb(
                  key: ValueKey('feedback-image-$i'),
                  dataUrl: _images[i],
                  onRemove: () => setState(() => _images.removeAt(i)),
                ),
              if (_images.length < _maxImages)
                GestureDetector(
                  key: const ValueKey('feedback-add-image'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _addImages,
                  child: Container(
                    width: 76,
                    height: 76,
                    decoration: BoxDecoration(
                      color: C.fill,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: C.hairline),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.image, size: 20, color: C.text3),
                        const SizedBox(height: 4),
                        Text('添加图片', style: ts(10.5, color: C.text3)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: CtaBtn(
              '提交反馈',
              busy: _submitting,
              key: const ValueKey('feedback-submit'),
              onTap: _canSubmit && !_submitting ? _submit : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _FeedbackThumb extends StatelessWidget {
  final String dataUrl;
  final VoidCallback onRemove;
  const _FeedbackThumb({Key? key, required this.dataUrl, required this.onRemove})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 76,
      height: 76,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: DataImage(dataUrl, width: 76, height: 76, fit: BoxFit.cover),
          ),
          Positioned(
            top: -6,
            right: -6,
            child: GestureDetector(
              key: const ValueKey('feedback-image-remove'),
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              child: Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: C.toastBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: C.bg, width: 1.5),
                ),
                child: Icon(LucideIcons.x, size: 12, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
