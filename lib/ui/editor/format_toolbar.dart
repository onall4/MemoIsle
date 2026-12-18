import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'md_editing.dart';

/// 键盘上方的格式工具栏。每个按钮都只是对纯文本的一次变换，可撤销。
class FormatToolbar extends StatelessWidget {
  const FormatToolbar({super.key, required this.controller, required this.undo, this.onPhoto});

  final TextEditingController controller;
  final UndoHistoryController undo;
  final VoidCallback? onPhoto;

  void _apply(TextEditingValue Function(TextEditingValue) f) => controller.value = f(controller.value);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget b(IconData icon, String tip, VoidCallback? onTap) => IconButton(
          tooltip: tip,
          icon: Icon(icon, size: 22),
          color: cs.onSurface,
          disabledColor: cs.onSurfaceVariant.withValues(alpha: 0.35),
          onPressed: onTap,
        );
    Widget gap() => VerticalDivider(width: 12, indent: 12, endIndent: 12, color: cs.outlineVariant);

    // TextFieldTapRegion：点工具栏不算"点到输入框外面"，键盘和光标保持不动。
    return TextFieldTapRegion(
      child: Material(
        color: cs.surfaceContainerLow,
        child: Container(
          height: 48,
          decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            children: [
              ValueListenableBuilder<UndoHistoryValue>(
                valueListenable: undo,
                builder: (_, v, _) => Row(children: [
                  b(Icons.undo, '撤销', v.canUndo ? undo.undo : null),
                  b(Icons.redo, '重做', v.canRedo ? undo.redo : null),
                ]),
              ),
              gap(),
              b(Icons.title, '标题（再按切换级别）', () => _apply(MdActions.heading)),
              b(Icons.format_bold, '粗体', () => _apply((v) => MdActions.wrap(v, '**'))),
              b(Icons.format_italic, '斜体', () => _apply((v) => MdActions.wrap(v, '*'))),
              b(Icons.format_strikethrough, '删除线', () => _apply((v) => MdActions.wrap(v, '~~'))),
              gap(),
              b(Icons.check_box_outlined, '待办（再按勾选）', () => _apply(MdActions.task)),
              b(Icons.format_list_bulleted, '列表', () => _apply(MdActions.bullet)),
              b(Icons.format_list_numbered, '编号', () => _apply(MdActions.numbered)),
              b(Icons.format_indent_increase, '缩进', () => _apply(MdActions.indent)),
              b(Icons.format_indent_decrease, '减少缩进', () => _apply(MdActions.outdent)),
              gap(),
              b(Icons.format_quote, '引用', () => _apply(MdActions.quote)),
              b(Icons.code, '代码', () {
                final sel = controller.selection;
                final multiLine = sel.isValid && controller.text.substring(sel.start, sel.end).contains('\n');
                _apply(multiLine || (sel.isValid && sel.isCollapsed && _lineIsEmpty(controller.value))
                    ? MdActions.codeBlock
                    : (v) => MdActions.wrap(v, '`'));
              }),
              b(Icons.horizontal_rule, '分割线', () => _apply((v) => MdActions.insert(v, '---', ownLine: true))),
              b(Icons.schedule, '插入时间', () {
                final now = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());
                _apply((v) => MdActions.insert(v, now));
              }),
              if (onPhoto != null) ...[gap(), b(Icons.add_photo_alternate_outlined, '照片', onPhoto)],
            ],
          ),
        ),
      ),
    );
  }

  static bool _lineIsEmpty(TextEditingValue v) {
    final s = v.selection.start;
    final start = s == 0 ? 0 : v.text.lastIndexOf('\n', s - 1) + 1;
    final nl = v.text.indexOf('\n', s);
    return v.text.substring(start, nl < 0 ? v.text.length : nl).trim().isEmpty;
  }
}
