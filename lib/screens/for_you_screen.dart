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
import '../widgets/postcard.dart';

class ForYouScreen extends StatefulWidget {
  const ForYouScreen({
    super.key,
    required this.feed,
    required this.connected,
    required this.onSettings,
    required this.attach,
  });

  final ForYouFeed feed;
  final bool connected;
  final VoidCallback onSettings;
  final void Function(SupportMaterial, String, int) attach;

  @override
  State<ForYouScreen> createState() => _ForYouScreenState();
}

class _ForYouScreenState extends State<ForYouScreen> {
  bool archived = false, busy = false, failed = false;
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

  Future<void> _toggle(SupportMaterial entry) async {
    setState(() => busy = true);
    try {
      await feed.toggle(entry);
      if (mounted && selected == entry.id) _back();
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
    final file = feed.materials
        .where((m) => m.archived == archived && m.id == selected)
        .firstOrNull;
    final detail = file != null;
    final safeTop = MediaQuery.paddingOf(context).top;
    final toolbarHeight =
        kToolbarHeight +
        (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(
          0,
          double.infinity,
        );
    final topInset = safeTop + toolbarHeight;
    return PopScope(
      canPop: !detail && !archived && !searching,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (!detail && searching) {
          _setSearch(false);
        } else {
          _back(toggleArchive: !detail && archived);
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: detail ? _detail(file, topInset) : _list(topInset),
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
              if (!detail && searching) ...[
                ..._searchBar(),
              ] else if (!detail) ...[
                Expanded(
                  child: Text(
                    context.tr(archived ? '已归档' : '为你'),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.connected && feed.loaded)
                  IconButton(
                    tooltip: context.tr(archived ? '搜索归档资料' : '搜索资料'),
                    onPressed: () => _setSearch(true),
                    icon: const Icon(Icons.search_rounded, size: 22),
                    color: color,
                    constraints: target,
                  ),
                if (!archived)
                  IconButton(
                    onPressed: () => _back(toggleArchive: true),
                    tooltip: context.tr('归档'),
                    icon: const Icon(Icons.archive_outlined),
                    iconSize: 21,
                    color: color,
                    constraints: target,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _searchBar() {
    final colors = Theme.of(context).colorScheme;
    final prompt = context.tr(archived ? '搜索归档资料' : '搜索资料');
    return [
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
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)),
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
    ];
  }

  Widget _list(double topInset) {
    final query = _search.text.trim().toLowerCase();
    final papers = [
      for (final m in feed.materials)
        if (m.archived == archived &&
            (m.name.toLowerCase().contains(query) ||
                m.summary.toLowerCase().contains(query)))
          m,
    ];
    final empty = query.isNotEmpty
        ? '没有匹配的内容'
        : archived
        ? '还没有归档的资料。'
        : '准备好的资料会出现在这里。';
    final muted = TextStyle(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: EdgeInsets.only(top: topInset),
      child: RefreshIndicator(
        onRefresh: feed.refresh,
        child: CustomScrollView(
          key: PageStorageKey('support-$archived-$searching'),
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (!widget.connected)
              SliverToBoxAdapter(
                child: TextButton(
                  onPressed: widget.onSettings,
                  child: Text(context.tr('打开连接设置')),
                ),
              )
            else ...[
              if (feed.failed)
                SliverToBoxAdapter(
                  child: TextButton(
                    onPressed: feed.refresh,
                    child: Text(context.tr('读取失败，点击重试')),
                  ),
                ),
              if (!feed.failed && papers.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      context.tr(feed.loaded ? empty : '正在读取…'),
                      style: muted,
                    ),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 32),
                sliver: SliverList.separated(
                  itemCount: papers.length,
                  itemBuilder: (_, i) => _card(papers[i]),
                  separatorBuilder: (_, _) => const SizedBox(height: 16),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _card(SupportMaterial item) {
    final colors = Theme.of(context).colorScheme;
    final muted = colors.onSurfaceVariant;
    return Material(
      key: ValueKey(item.id),
      color: colors.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(19),
      clipBehavior: Clip.antiAlias,
      elevation: 2,
      shadowColor: colors.shadow.withValues(alpha: .13),
      child: InkWell(
        onTap: () => _open(item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Stack(
              children: [
                Postcard(id: item.id, title: item.title, summary: item.summary),
                if (!item.read)
                  Positioned(
                    left: 14,
                    top: 12,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xf2ffffff),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 4,
                          horizontal: 9,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Badge(backgroundColor: Color(0xff347bed)),
                            const SizedBox(width: 5),
                            Text(
                              context.tr('未读'),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: Color(0xff284466),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 15, 18, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, height: 1.6, color: muted),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _time(item.created),
                          style: TextStyle(fontSize: 12, color: muted),
                        ),
                      ),
                      Icon(Icons.arrow_forward_rounded, size: 17, color: muted),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(SupportMaterial file, double topInset) {
    final title = file.title;
    final markdown = RegExp(
      r'\.(md|markdown)$',
      caseSensitive: false,
    ).hasMatch(file.name);
    final body = content;
    final hasHeading = markdown && RegExp(r'^\s*#\s+\S').hasMatch(body ?? '');
    final colors = Theme.of(context).colorScheme;
    const actionStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(48, 46)),
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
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
                  '${file.name} · ${_time(file.created)}',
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
                if (!hasHeading) const SizedBox(height: 22),
                if (failed)
                  TextButton(
                    onPressed: () => _open(file),
                    child: Text(context.tr('读取失败，点击重试')),
                  )
                else if (markdown && body != null)
                  MarkdownContent(
                    body,
                    article: true,
                    onSelection: (text) => _quote = text.trim(),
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
                if (_files.isNotEmpty)
                  MaterialDownloads(
                    feed: feed,
                    materialId: file.id,
                    files: _files,
                  ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            children: [
              FilledButton.icon(
                style: actionStyle,
                onPressed: content == null || busy
                    ? null
                    : () => widget.attach(file, content!, _files.length),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
                label: Text(context.tr('带到对话')),
              ),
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
                onPressed: busy ? null : () => _toggle(file),
                icon: Icon(
                  archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                  size: 17,
                ),
                label: Text(context.tr(archived ? '移回已备好' : '归档')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
