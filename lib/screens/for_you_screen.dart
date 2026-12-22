import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/for_you.dart';
import '../data/material_download.dart';
import '../widgets/material_downloads.dart';
import '../l10n/app_language.dart';
import '../widgets/markdown_content.dart';
import '../widgets/material_annotations.dart';
import '../widgets/shared.dart';

enum _View { all, materials, focuses }

class ForYouScreen extends StatefulWidget {
  const ForYouScreen({
    super.key,
    required this.feed,
    required this.connected,
    required this.onSettings,
    required this.bring,
    required this.attach,
  });

  final ForYouFeed feed;
  final bool connected;
  final VoidCallback onSettings;
  final ValueChanged<String> bring;
  final void Function(SupportMaterial, String, int) attach;

  @override
  State<ForYouScreen> createState() => _ForYouScreenState();
}

class _ForYouScreenState extends State<ForYouScreen> {
  bool archived = false, busy = false, failed = false;
  _View view = _View.all;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  bool searching = false;
  String? selected, content;
  String _quote = '';
  List<MaterialFile> _files = const [];
  int request = 0;
  int? openedVersion;
  ForYouFeed get feed => widget.feed;

  @override
  void initState() {
    super.initState();
    feed.addListener(_refreshOpenFile);
    unawaited(feed.refresh());
  }

  @override
  void didUpdateWidget(ForYouScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.feed != feed) {
      oldWidget.feed.removeListener(_refreshOpenFile);
      feed.addListener(_refreshOpenFile);
      _back();
      unawaited(feed.refresh());
    }
  }

  void _refreshOpenFile() {
    if (selected == null || openedVersion == null) return;
    final file = feed.materials.where((m) => m.id == selected).firstOrNull;
    if (file != null && file.version != openedVersion) unawaited(_open(file));
  }

  @override
  void dispose() {
    feed.removeListener(_refreshOpenFile);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _setSearch(bool open) {
    _search.clear();
    setState(() => searching = open);
    if (open) _searchFocus.requestFocus();
  }

  void _back({bool toggleArchive = false}) {
    request++;
    setState(() {
      if (toggleArchive) {
        archived = !archived;
        searching = false;
        _search.clear();
      }
      selected = null;
      openedVersion = null;
      content = null;
      failed = false;
    });
  }

  Future<void> _open(SupportMaterial m) async {
    final ticket = ++request;
    setState(() {
      selected = m.id;
      _files = const [];
      _quote = '';
      openedVersion = m.version;
      content = null;
      failed = false;
    });
    try {
      final detail = await feed.open(m);
      if (mounted && ticket == request) {
        setState(() {
          content = detail.text;
          _files = detail.files;
        });
      }
    } catch (_) {
      if (mounted && ticket == request) setState(() => failed = true);
    }
  }

  Future<void> _toggle(Object entry) async {
    setState(() => busy = true);
    try {
      await feed.toggle(entry);
      if (mounted && entry is SupportMaterial && selected == entry.id) _back();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.tr('操作失败，请重试。'))));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _time(DateTime time) => DateFormat(
    context.appLanguage == AppLanguage.english ? 'MMM d, HH:mm' : 'M月d日 HH:mm',
    'en_US',
  ).format(time);

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: feed, builder: (context, _) => _page());

  Widget _page() {
    final files = feed.materials.where((m) => m.archived == archived).toList();
    final file = files.where((m) => m.id == selected).firstOrNull;
    final focus = feed.focuses.where((f) => f.id == selected).firstOrNull;
    final detail = file != null || focus != null;
    final safeTop = MediaQuery.paddingOf(context).top;
    final toolbarHeight =
        kToolbarHeight +
        (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(
          0,
          double.infinity,
        );
    final topInset = safeTop + toolbarHeight;
    return PopScope(
      canPop: !detail && !archived,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back(toggleArchive: !detail && archived);
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: detail
                  ? _detail(file, focus, topInset)
                  : _list(files, topInset),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: _header(safeTop, toolbarHeight, detail),
          ),
        ],
      ),
    );
  }

  Widget _header(double safeTop, double toolbarHeight, bool detail) {
    final color = Theme.of(context).colorScheme.onSurface;
    const target = BoxConstraints(minWidth: 48, minHeight: 48);
    final backLabel = detail
        ? '返回列表'
        : archived
        ? '返回为你'
        : '返回对话';
    return FadingPageHeader(
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, safeTop, 8, 0),
        child: SizedBox(
          height: toolbarHeight,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: () => Navigator.maybePop(context),
                tooltip: context.tr(backLabel),
                icon: const Icon(Icons.chevron_left_rounded),
                color: color,
                constraints: target,
              ),
              if (!archived && !detail)
                IconButton(
                  onPressed: () => _back(toggleArchive: true),
                  tooltip: context.tr('归档'),
                  icon: const Icon(Icons.archive_outlined),
                  iconSize: 18,
                  color: color,
                  constraints: target,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(List<SupportMaterial> files, double topInset) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final query = _search.text.trim().toLowerCase();
    bool matches(String field) => field.toLowerCase().contains(query);
    final papers = [
      if (archived || view != _View.focuses)
        for (final (index, m) in files.indexed)
          if (matches(m.name) || matches(m.summary)) (index, m),
    ];
    final work = [
      if (!archived && view != _View.materials)
        for (final (index, f) in feed.focuses.indexed)
          if (matches(f.goal) || matches(f.next)) (index, f),
    ];
    final empty = query.isNotEmpty
        ? '没有匹配的内容'
        : archived
        ? '还没有归档的资料。'
        : switch (view) {
            _View.all => '资料和跟进事项会出现在这里。',
            _View.materials => '准备好的资料会出现在这里。',
            _View.focuses => '暂时没有跟进中的事项。',
          };
    return Padding(
      padding: EdgeInsets.only(top: topInset + 4),
      child: Column(
        children: [
          _bar(files.length),
          Expanded(
            child: RefreshIndicator(
              onRefresh: feed.refresh,
              child: ListView(
                key: PageStorageKey('support-$archived-$view-$searching'),
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 32),
                children: [
                  if (!widget.connected)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: widget.onSettings,
                        child: Text(context.tr('打开连接设置')),
                      ),
                    )
                  else ...[
                    if (feed.failed)
                      TextButton(
                        onPressed: feed.refresh,
                        child: Text(context.tr('读取失败，点击重试')),
                      ),
                    if (!feed.loaded && !feed.failed)
                      Text(context.tr('正在读取…'), style: muted),
                    if (feed.loaded) ...[
                      if (papers.isEmpty && work.isEmpty)
                        Text(context.tr(empty), style: muted),
                      for (final (index, item) in papers)
                        _row(
                          item.title,
                          item.summary,
                          index,
                          () => _open(item),
                          time: _time(item.created),
                          unread: !item.read,
                        ),
                      if (work.isNotEmpty && view == _View.all)
                        _heading(context.tr('正在跟进'), first: papers.isEmpty),
                      for (final (index, item) in work)
                        _row(
                          item.goal,
                          item.paused || !item.standalone && !feed.enabled
                              ? context.tr('已暂停')
                              : item.next,
                          index,
                          () => setState(() => selected = item.id),
                        ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bar(int count) {
    final gap = context.appLanguage == AppLanguage.english ? 12.0 : 20.0;
    final colors = Theme.of(context).colorScheme;
    final prompt = context.tr(
      archived
          ? '搜索归档资料'
          : switch (view) {
              _View.all => '搜索资料和跟进事项',
              _View.materials => '搜索资料',
              _View.focuses => '搜索跟进事项',
            },
    );
    return Padding(
      padding: const EdgeInsets.only(left: 20, right: 12),
      child: Row(
        children: [
          if (searching) ...[
            Expanded(
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: prompt,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: context.tr('清除搜索'),
                          onPressed: () => _setSearch(true),
                          icon: const Icon(Icons.close_rounded, size: 17),
                        ),
                  filled: true,
                  fillColor: colors.surfaceContainerLowest,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(13),
                    borderSide: BorderSide(color: colors.outlineVariant),
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: () => _setSearch(false),
              child: Text(context.tr('取消')),
            ),
          ] else ...[
            Expanded(
              child: archived || !widget.connected || !feed.loaded
                  ? Semantics(
                      header: true,
                      child: Text(
                        context.tr(archived ? '已归档' : '为你'),
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _tab(_View.all, context.tr('为你')),
                          SizedBox(width: gap),
                          _tab(_View.materials, context.tr('资料'), count),
                          SizedBox(width: gap),
                          _tab(
                            _View.focuses,
                            context.tr('跟进'),
                            feed.focuses.length,
                          ),
                        ],
                      ),
                    ),
            ),
            if (widget.connected && feed.loaded)
              IconButton(
                tooltip: prompt,
                onPressed: () => _setSearch(true),
                icon: const Icon(Icons.search_rounded, size: 22),
                color: colors.onSurfaceVariant,
              ),
          ],
        ],
      ),
    );
  }

  Widget _tab(_View id, String label, [int count = 0]) {
    final active = id == view;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: active,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => setState(() => view = id),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 46),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: context.appLanguage == AppLanguage.english
                            ? 14
                            : active
                            ? 21
                            : 16,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                      ),
                    ),
                    if (count > 0) ...[
                      const SizedBox(width: 5),
                      Text(
                        '$count',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Positioned(
                bottom: 0,
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  width: active ? 22 : 0,
                  height: 3,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(String text, {bool first = false}) => Padding(
    padding: EdgeInsets.only(top: first ? 0 : 24, bottom: 12),
    child: Text(
      text,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    ),
  );

  Widget _row(
    String title,
    String subtitle,
    int index,
    VoidCallback onTap, {
    String? time,
    bool unread = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    final file = time != null;
    final tint = index.isEven
        ? colors.primary
        : file
        ? const Color(0xffbd8436)
        : const Color(0xff369c86);
    return Padding(
      padding: EdgeInsets.only(bottom: file ? 12 : 2),
      child: Material(
        color: file ? colors.surfaceContainerLowest : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: file
              ? BorderSide(color: colors.outlineVariant)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: file ? 14 : 6,
              vertical: file ? 15 : 12,
            ),
            child: Row(
              children: [
                Container(
                  width: file ? 46 : 38,
                  height: file ? 62 : 38,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(file ? 9 : 20),
                    border: file
                        ? Border(
                            left: BorderSide(
                              color: tint.withValues(alpha: .13),
                              width: 4,
                            ),
                          )
                        : null,
                  ),
                  child: Icon(
                    file
                        ? (index.isEven
                              ? Icons.description_outlined
                              : Icons.menu_book_rounded)
                        : Icons.track_changes_outlined,
                    color: tint,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (time != null) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 7,
                          children: [
                            Text(
                              time,
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                            if (unread)
                              Semantics(
                                label: context.tr('未查看'),
                                child: Badge(backgroundColor: colors.primary),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 19,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _detail(SupportMaterial? file, SupportFocus? focus, double topInset) {
    final title = file?.title ?? focus!.goal;
    final markdown =
        file == null ||
        RegExp(r'\.(md|markdown)$', caseSensitive: false).hasMatch(file.name);
    final body = focus?.next ?? content;
    final hasHeading =
        file != null && markdown && RegExp(r'^\s*#\s+\S').hasMatch(body ?? '');
    final colors = Theme.of(context).colorScheme;
    final paused = focus?.paused ?? false;
    final enabled = feed.enabled || focus?.standalone == true;
    final actionStyle = file == null
        ? null
        : const ButtonStyle(
            minimumSize: WidgetStatePropertyAll(Size(48, 46)),
            padding: WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 10),
            ),
          );
    return Padding(
      padding: EdgeInsets.fromLTRB(20, topInset, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              children: [
                Text(
                  file != null
                      ? '${file.name} · ${_time(file.created)}'
                      : context.tr(paused || !enabled ? '已暂停' : '正在跟进'),
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 12),
                if (!hasHeading)
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 23,
                    ),
                  ),
                if (focus != null)
                  _heading(context.tr('下一步'))
                else if (!hasHeading)
                  const SizedBox(height: 22),
                if (failed && file != null)
                  TextButton(
                    onPressed: () => _open(file),
                    child: Text(context.tr('读取失败，点击重试')),
                  )
                else if (markdown && body != null)
                  MarkdownContent(
                    body,
                    article: true,
                    onSelection: file == null
                        ? null
                        : (text) => _quote = text.trim(),
                  )
                else
                  SelectableText(
                    body ?? context.tr('正在读取…'),
                    onSelectionChanged: (selection, _) {
                      _quote = selection.isValid && body != null
                          ? selection.textInside(body).trim()
                          : '';
                    },
                    style: const TextStyle(fontSize: 15.5, height: 1.85),
                  ),
                if (file != null && _files.isNotEmpty)
                  MaterialDownloads(
                    feed: feed,
                    materialId: file.id,
                    files: _files,
                  ),
              ],
            ),
          ),
          Wrap(
            spacing: file == null ? 10 : 8,
            children: [
              FilledButton.icon(
                style: actionStyle,
                onPressed: file == null
                    ? () => widget.bring('$title\n${focus!.next}')
                    : content == null || busy
                    ? null
                    : () => widget.attach(file, content!, _files.length),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                label: Text(context.tr('带到对话')),
              ),
              if (file != null)
                OutlinedButton.icon(
                  style: actionStyle,
                  onPressed: content == null || busy
                      ? null
                      : () => showMaterialAnnotations(
                          context,
                          feed: feed,
                          file: file,
                          quote: _quote,
                        ),
                  icon: const Icon(Icons.edit_note_rounded, size: 18),
                  label: Text(context.tr('批注')),
                ),
              OutlinedButton.icon(
                style: actionStyle,
                onPressed: busy || focus != null && !enabled
                    ? null
                    : () => _toggle(file ?? focus!),
                icon: Icon(
                  file != null
                      ? (archived
                            ? Icons.unarchive_outlined
                            : Icons.archive_outlined)
                      : paused
                      ? Icons.play_arrow_rounded
                      : Icons.pause_rounded,
                  size: 17,
                ),
                label: Text(
                  context.tr(
                    file != null
                        ? (archived ? '移回已备好' : '归档')
                        : paused
                        ? '恢复跟进'
                        : '暂停跟进',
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
