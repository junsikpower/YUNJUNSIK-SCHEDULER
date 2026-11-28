import 'package:flutter/material.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../engine/schedule_parser.dart';

class DocumentSection {
  String text;
  DocumentSection(this.text);
}

// Keep the saved document byte-for-byte in one source string, while laying out
// only the visible date sections. Editing never rewrites a composing field.
class VirtualDocumentEditor extends StatefulWidget {
  final TextEditingController controller;
  final TextStyle style;
  final String hintText;
  final bool readOnly;
  final ValueChanged<Object>? onTap;
  const VirtualDocumentEditor({
    super.key,
    required this.controller,
    required this.style,
    this.hintText = '',
    this.readOnly = false,
    this.onTap,
  });
  @override
  State<VirtualDocumentEditor> createState() => _VirtualDocumentEditorState();
}

List<DocumentSection> splitDocumentSections(String text) {
  if (text.isEmpty) return [DocumentSection('')];
  final result = <DocumentSection>[];
  var buffer = StringBuffer();
  var memo = false;
  for (final match in RegExp(r'[^\n]*\n|[^\n]+$').allMatches(text)) {
    final line = match.group(0)!;
    if (buffer.isNotEmpty &&
        ((!memo && ScheduleParser.isDateLine(line.trimRight())) ||
            buffer.length > 8000)) {
      result.add(DocumentSection(buffer.toString()));
      buffer = StringBuffer();
    }
    buffer.write(line);
    if ('```'.allMatches(line).length.isOdd) memo = !memo;
  }
  if (buffer.isNotEmpty) result.add(DocumentSection(buffer.toString()));
  return result;
}

class _VirtualDocumentEditorState extends State<VirtualDocumentEditor> {
  late List<DocumentSection> _sections;
  final _scroll = ItemScrollController();
  final _keys = <DocumentSection, GlobalKey<_SectionFieldState>>{};
  String _ownText = '';
  bool _writing = false;
  int _seek = 0;

  @override
  void initState() {
    super.initState();
    _ownText = widget.controller.text;
    _sections = splitDocumentSections(_ownText);
    widget.controller.addListener(_masterChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_masterChanged);
    super.dispose();
  }

  void _masterChanged() {
    if (_writing) return;
    if (widget.controller.text != _ownText) {
      _ownText = widget.controller.text;
      setState(() {
        _sections = splitDocumentSections(_ownText);
        _keys.clear();
      });
    }
    final selection = widget.controller.selection;
    if (!selection.isValid) return;
    final request = ++_seek;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || request != _seek) return;
      var start = 0;
      for (var index = 0; index < _sections.length; index++) {
        final section = _sections[index];
        if (selection.start <= start + section.text.length ||
            index == _sections.length - 1) {
          if (_scroll.isAttached) {
            await _scroll.scrollTo(
              index: index,
              duration: const Duration(milliseconds: 150),
              alignment: .12,
            );
          }
          if (!mounted || request != _seek) return;
          _keys[section]?.currentState?.select(
            TextSelection(
              baseOffset: (selection.baseOffset - start).clamp(
                0,
                section.text.length,
              ),
              extentOffset: (selection.extentOffset - start).clamp(
                0,
                section.text.length,
              ),
            ),
          );
          break;
        }
        start += section.text.length;
      }
    });
  }

  void _changed(DocumentSection section, TextEditingValue value) {
    final start = _sections
        .takeWhile((s) => !identical(s, section))
        .fold<int>(0, (n, s) => n + s.text.length);
    section.text = value.text;
    _ownText = _sections.map((s) => s.text).join();
    _writing = true;
    widget.controller.value = TextEditingValue(
      text: _ownText,
      selection: TextSelection(
        baseOffset:
            start + value.selection.baseOffset.clamp(0, value.text.length),
        extentOffset:
            start + value.selection.extentOffset.clamp(0, value.text.length),
      ),
      composing: value.composing.isValid
          ? TextRange(
              start: start + value.composing.start,
              end: start + value.composing.end,
            )
          : TextRange.empty,
    );
    _writing = false;
  }

  @override
  Widget build(BuildContext context) => ScrollablePositionedList.builder(
    itemScrollController: _scroll,
    padding: const EdgeInsets.only(bottom: 120),
    itemCount: _sections.length,
    itemBuilder: (context, index) {
      final section = _sections[index];
      final key = _keys.putIfAbsent(
        section,
        () => GlobalKey<_SectionFieldState>(),
      );
      return _SectionField(
        key: key,
        text: section.text,
        style: widget.style,
        hint: index == 0 ? widget.hintText : '',
        onChanged: (v) => _changed(section, v),
        readOnly: widget.readOnly,
        onTap: () => widget.onTap?.call(section),
      );
    },
  );
}

class _SectionField extends StatefulWidget {
  final String text, hint;
  final TextStyle style;
  final ValueChanged<TextEditingValue> onChanged;
  final bool readOnly;
  final VoidCallback onTap;
  const _SectionField({
    super.key,
    required this.text,
    required this.style,
    required this.hint,
    required this.onChanged,
    required this.readOnly,
    required this.onTap,
  });
  @override
  State<_SectionField> createState() => _SectionFieldState();
}

class _SectionFieldState extends State<_SectionField> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.text)
      ..addListener(_changed);
  }

  void _changed() => widget.onChanged(_controller.value);
  void select(TextSelection selection) {
    _controller.selection = selection;
    _focus.requestFocus();
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    focusNode: _focus,
    readOnly: widget.readOnly,
    showCursor: true,
    onTapAlwaysCalled: true,
    onTap: widget.onTap,
    style: widget.style,
    maxLines: null,
    minLines: 1,
    keyboardType: TextInputType.multiline,
    decoration: InputDecoration(
      isDense: true,
      border: InputBorder.none,
      contentPadding: EdgeInsets.zero,
      hintText: widget.hint,
    ),
  );
}
