import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/agent_api.dart';
import '../data/for_you.dart';
import '../l10n/app_language.dart';

Future<void> showMaterialAnnotations(
  BuildContext context, {
  required ForYouFeed feed,
  required SupportMaterial file,
  required String quote,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
  showDragHandle: true,
  builder: (context) => _Annotations(feed, file, quote),
);

class _Annotations extends StatefulWidget {
  const _Annotations(this.feed, this.file, this.quote);
  final ForYouFeed feed;
  final SupportMaterial file;
  final String quote;

  @override
  State<_Annotations> createState() => _AnnotationsState();
}

class _AnnotationsState extends State<_Annotations> {
  late final _connection = widget.feed.connectionKey;
  final _draft = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  List<MaterialAnnotation>? _notes;
  MaterialAnnotation? _editing;
  String? _error;
  bool _busy = false;
  String get _quote => _editing?.quote ?? widget.quote;

  @override
  void initState() {
    super.initState();
    unawaited(_request());
  }

  @override
  void dispose() {
    _focus.dispose();
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _request([Json? change]) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final notes = await widget.feed.annotations(
        widget.file,
        connectionKey: _connection,
        change: change,
      );
      if (!mounted) return;
      setState(() {
        _notes = notes;
        if (change != null && change['action'] != 'delete') {
          _editing = null;
          _draft.clear();
          _focus.unfocus();
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is ApiError && error.status == 409 || error is StateError
            ? '资料或批注已更新，请重新打开查看。'
            : change == null
            ? '无法读取批注，请检查连接和服务端版本。'
            : '操作失败，请重试。';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _edit(MaterialAnnotation? note) {
    setState(() {
      _error = null;
      _editing = note;
      _draft.text = note?.text ?? '';
    });
    if (note != null) {
      _scroll.jumpTo(0);
      _focus.requestFocus();
    }
  }

  Future<void> _delete(MaterialAnnotation note) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('确定删除这条批注吗？')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              context.tr('删除'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _request({
        'action': 'delete',
        'annotation_id': note.id,
        'version': note.version,
      });
    }
  }

  Widget _excerpt(String quote) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.only(left: 12),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(width: 3, color: colors.primary)),
      ),
      constraints: const BoxConstraints(maxHeight: 120),
      child: SingleChildScrollView(
        primary: false,
        child: Text(quote, style: TextStyle(color: colors.onSurfaceVariant)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tooLong = _quote.runes.length > 8000;
    final editing = _editing;
    final stamp = DateFormat(
      context.appLanguage == AppLanguage.english
          ? 'MMM d, HH:mm'
          : 'M月d日 HH:mm',
      'en_US',
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ListView(
          controller: _scroll,
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr(editing == null ? '批注' : '编辑批注'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: context.tr('关闭'),
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            Text(
              widget.file.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            if (tooLong)
              Text(
                context.tr('选中的文字太长，请缩短到 8000 字以内。'),
                style: TextStyle(color: colors.error),
              )
            else if (_quote.isNotEmpty)
              _excerpt(_quote),
            TextField(
              controller: _draft,
              focusNode: _focus,
              readOnly: _busy && _notes != null,
              minLines: 3,
              maxLines: 6,
              maxLength: 4000,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: context.tr('写下批注…'),
                counterText: '',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (editing != null)
                  TextButton(
                    onPressed: _busy ? null : () => _edit(null),
                    child: Text(context.tr('取消')),
                  ),
                FilledButton(
                  onPressed:
                      _busy ||
                          _notes == null ||
                          tooLong ||
                          _draft.text.trim().isEmpty
                      ? null
                      : () => _request({
                          'action': editing == null ? 'add' : 'edit',
                          'version': editing?.version ?? widget.file.version,
                          'text': _draft.text.trim(),
                          if (editing == null)
                            'quote': widget.quote
                          else
                            'annotation_id': editing.id,
                        }),
                  child: Text(context.tr('保存批注')),
                ),
              ],
            ),
            if (_busy)
              const LinearProgressIndicator()
            else if (_error != null) ...[
              Text(context.tr(_error!), style: TextStyle(color: colors.error)),
              if (_notes == null)
                TextButton(
                  onPressed: () => _request(),
                  child: Text(context.tr('重试')),
                ),
            ] else if (_notes?.isEmpty == true && _quote.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  context.tr('选中文字后点「批注」，可以引用原文。'),
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              ),
            for (final note in _notes ?? const <MaterialAnnotation>[]) ...[
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      [
                        stamp.format(note.updated),
                        if (note.quote.isNotEmpty &&
                            note.materialVersion != widget.file.version)
                          context.tr('旧版摘录'),
                      ].join(' · '),
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: context.tr('编辑批注'),
                    onPressed:
                        _busy ||
                            editing != null ||
                            _draft.text.trim().isNotEmpty
                        ? null
                        : () => _edit(note),
                    icon: const Icon(Icons.edit_outlined, size: 19),
                  ),
                  IconButton(
                    tooltip: context.tr('删除批注'),
                    onPressed: _busy || editing != null
                        ? null
                        : () => _delete(note),
                    icon: const Icon(Icons.delete_outline, size: 20),
                  ),
                ],
              ),
              if (note.quote.isNotEmpty) _excerpt(note.quote),
              SelectionArea(
                child: Text(
                  note.text,
                  style: const TextStyle(fontSize: 15, height: 1.6),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
