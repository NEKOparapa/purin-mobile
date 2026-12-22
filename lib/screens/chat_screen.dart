import 'package:intl/intl.dart';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import '../l10n/app_language.dart';
import '../data/agent_api.dart';
import '../data/chat_attachment.dart';
import '../data/device_inbox.dart';
import '../data/island_activity.dart';
import '../data/mobile_session.dart';
import '../data/question.dart';
import '../widgets/app_theme.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/chat_composer.dart';
import '../widgets/chat_mascot.dart';
import '../widgets/markdown_content.dart';
import '../widgets/mascot_island.dart';
import '../widgets/question_cards.dart';
import '../widgets/shared.dart';
import 'connection_screen.dart';
import '../widgets/notice_card.dart';
import 'for_you_screen.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.session});
  final MobileSession session;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  PageRoute<void>? _forYouRoute;
  ({String id, Connection? connection})? _systemFold;
  final _cardKey = GlobalKey();
  final _composer = GlobalKey<ChatComposerState>();
  String? _targetId;
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  int _lastCount = 0;
  String? _scope;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_updateFocus);
    widget.session.inbox.onOpen = _openNotice;
    IslandActivity.listenForOpen(_returnToChat);
  }

  void _returnToChat() {
    if (_systemFold != null) setState(() => _systemFold = null);
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  int _openRequest = 0;

  Future<void> _openNotice(String scope, String id) async {
    final inbox = widget.session.inbox;
    if (!mounted || scope != inbox.connection?.scope) return;
    _returnToChat();
    final request = ++_openRequest;
    bool current() =>
        mounted && request == _openRequest && scope == inbox.connection?.scope;
    final notice = await inbox.findNotice(id);
    if (!current() || notice == null) return;
    setState(() => _targetId = id);
    // A lazy list may not have built an older card yet. Walk back from the
    // newest messages until it is laid out, then center that exact card.
    await WidgetsBinding.instance.endOfFrame;
    if (!current() || !_scroll.hasClients) return;
    if (_cardKey.currentContext == null) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
    while (current() && _scroll.hasClients && _cardKey.currentContext == null) {
      await WidgetsBinding.instance.endOfFrame;
      if (!current() ||
          !_scroll.hasClients ||
          _cardKey.currentContext != null) {
        break;
      }
      if (_scroll.offset <= 0 || _scroll.position.viewportDimension <= 0) break;
      _scroll.jumpTo(
        (_scroll.offset - _scroll.position.viewportDimension * .8).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        ),
      );
    }
    if (!current()) return;
    final target = _cardKey.currentContext;
    if (target != null && target.mounted) {
      await Scrollable.ensureVisible(target, alignment: .5);
      if (current()) {
        try {
          await inbox.markRead(notice);
        } catch (_) {
          /* Keep the card available offline. */
        }
      }
    }
  }

  void _updateFocus() => setState(() {});

  void _foldAssistant() {
    if (_systemFold != null || _forYouRoute != null) return;
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    if (defaultTargetPlatform == TargetPlatform.android) {
      setState(
        () => _systemFold = (id: id, connection: widget.session.connection),
      );
    } else {
      _openForYou(islandId: id);
    }
  }

  void _systemFoldResult(String id, String? result) {
    if (!mounted || _systemFold?.id != id || result == 'promoted') return;
    setState(() => _systemFold = null);
    if (result == 'cancelled' || ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    _openForYou(islandId: id);
    final message = switch (result) {
      'disabled' => context.tr('通知权限或助手胶囊通知已关闭，当前在应用内显示'),
      'notPromoted' => context.tr('系统未显示实时胶囊，当前在应用内显示'),
      'unavailable' => context.tr('系统胶囊暂时不可用，当前在应用内显示'),
      _ => null,
    };
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  void _openForYou({String? islandId}) {
    if (_systemFold != null) setState(() => _systemFold = null);
    if (_forYouRoute?.isCurrent ?? false) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _openRequest++;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Widget page(BuildContext context) => _forYouPage(context, islandId);
    final PageRoute<void> route =
        Theme.of(context).platform == TargetPlatform.iOS
        ? CupertinoPageRoute<void>(builder: page)
        : PageRouteBuilder<void>(
            transitionDuration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 210),
            reverseTransitionDuration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 170),
            pageBuilder: (context, _, _) => page(context),
            transitionsBuilder: (context, animation, _, child) =>
                SlideTransition(
                  position: animation.drive(
                    Tween(
                      begin: const Offset(0, .13),
                      end: Offset.zero,
                    ).chain(CurveTween(curve: Curves.easeOutCubic)),
                  ),
                  child: FadeTransition(opacity: animation, child: child),
                ),
          );
    _forYouRoute = route;
    widget.session.page('为你');
    Navigator.of(context).push(route).then((_) {
      if (!mounted || _forYouRoute != route) return;
      _forYouRoute = null;
      widget.session.page('Agent 对话');
    });
  }

  Widget _forYouPage(BuildContext context, String? islandId) {
    final session = widget.session;
    final safeTop = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: SafeArea(
        top: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ListenableBuilder(
              listenable: session,
              builder: (context, _) => ForYouScreen(
                key: ObjectKey(session.connection),
                feed: session.forYou,
                connected: session.connection != null,
                onSettings: _settings,
                attach: (file, content, count) {
                  final composer = _composer.currentState;
                  if (composer == null ||
                      composer.widget.connection != session.connection) {
                    return;
                  }
                  composer.attachMaterial(
                    ChatAttachment.material(
                      id: file.id,
                      version: file.version,
                      count: count,
                      name: file.name,
                      title: file.title,
                      summary: file.summary,
                      content: content,
                    ),
                  );
                  Navigator.of(context).pop();
                  _focus.requestFocus();
                },
                bring: (text) {
                  final old = _input.text;
                  Navigator.of(context).pop();
                  _fillPrompt(old.isEmpty ? text : '$old\n\n$text');
                },
              ),
            ),
            if (islandId != null)
              Positioned.fill(
                top: safeTop,
                child: ListenableBuilder(
                  listenable: session,
                  builder: (context, _) => MascotIsland(
                    key: ObjectKey(session.connection),
                    islandId: islandId,
                    session: session,
                    onReturn: _returnToChat,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _settings() async {
    if (ModalRoute.isCurrentOf(context) != true &&
        _forYouRoute?.isCurrent != true) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    widget.session.page('连接与采集');
    final page = ConnectionScreen(session: widget.session);
    await Navigator.of(context).push(appleRoute<void>(page));
    if (!mounted) return;
    if (_forYouRoute?.isCurrent ?? false) {
      widget.session.page('为你');
    } else if (ModalRoute.isCurrentOf(context) ?? false) {
      widget.session.page('Agent 对话');
    }
  }

  Widget _settingsButton() => IconButton(
    tooltip: context.tr('设置'),
    icon: const Settings2Icon(),
    iconSize: 20,
    color: Theme.of(context).colorScheme.onSurface,
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    onPressed: _settings,
  );

  void _scrollAfterSend() {
    if (_scroll.hasClients) {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent + 120,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  void dispose() {
    IslandActivity.listenForOpen(null);
    widget.session.inbox.onOpen = null;
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom > 0;
    final availableHeight =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    final compact = keyboard || availableHeight < 480;
    final showHeader = !keyboard || availableHeight >= 200;
    final toolbarHeight =
        (compact ? 38 : 54) + media.textScaler.scale(13) * 1.3;
    final topInset =
        media.padding.top +
        (showHeader ? toolbarHeight + (compact ? 2 : 14) : 0);
    final chatVisible = ModalRoute.isCurrentOf(context) ?? true;
    return AtmosphereBackground(
      child: ListenableBuilder(
        listenable: Listenable.merge([session, session.inbox]),
        builder: (context, _) {
          final messages = session.messages;
          final last = messages.lastOrNull;
          final thinking =
              last?['role'] == 'user' &&
              const {'sending', 'queued', 'running'}.contains(last?['status']);
          final itemCount =
              messages.length +
              session.inbox.notices.length +
              (thinking ? 1 : 0);
          final scope = session.connection?.scope;
          if (_systemFold case final fold?
              when fold.connection != session.connection) {
            _systemFold = null;
          }
          if (scope != _scope || itemCount != _lastCount) {
            final follow =
                scope != _scope ||
                !_scroll.hasClients ||
                _scroll.position.extentAfter < 90;
            _scope = scope;
            _lastCount = itemCount;
            if (follow && chatVisible) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _scroll.hasClients) {
                  _scroll.jumpTo(_scroll.position.maxScrollExtent);
                }
              });
            }
          }

          return Scaffold(
            backgroundColor: Colors.transparent,
            body: SafeArea(
              top: false,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: _chatPane(
                        session,
                        thinking: thinking,
                        keyboard: keyboard,
                        topInset: topInset,
                      ),
                    ),
                  ),
                  if (showHeader)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: FadingPageHeader(
                        child: Padding(
                          padding: EdgeInsets.only(top: media.padding.top),
                          child: _header(
                            session,
                            messages,
                            thinking,
                            compact,
                            toolbarHeight,
                          ),
                        ),
                      ),
                    ),
                  if (_systemFold case final fold?) ...[
                    const ModalBarrier(
                      dismissible: false,
                      color: Colors.transparent,
                    ),
                    MascotIsland(
                      key: ValueKey(fold.id),
                      session: session,
                      islandId: fold.id,
                      onReturn: _returnToChat,
                      onSystemFold: (result) =>
                          _systemFoldResult(fold.id, result),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _header(
    MobileSession session,
    List<Json> messages,
    bool thinking,
    bool compact,
    double toolbarHeight,
  ) {
    final scope = session.connection?.scope;
    final reply = messages.reversed
        .where((m) => m['role'] == 'assistant')
        .firstOrNull;
    return Padding(
      padding: EdgeInsets.fromLTRB(8, compact ? 0 : 6, 8, compact ? 2 : 8),
      child: SizedBox(
        height: toolbarHeight,
        child: NavigationToolbar(
          middleSpacing: 0,
          leading: ListenableBuilder(
            listenable: session.forYou,
            builder: (_, _) => _ForYouEntry(
              unread: session.forYou.unread,
              onPressed: _openForYou,
            ),
          ),
          middle: FittedBox(
            fit: BoxFit.scaleDown,
            child: ChatMascot(
              key: ValueKey(scope),
              input: _input,
              focus: _focus,
              thinking: thinking,
              replyId: reply?['id'] as String?,
              historyLoaded: session.chatHistoryLoaded,
              compact: compact,
              onFold: _foldAssistant,
            ),
          ),
          trailing: _settingsButton(),
        ),
      ),
    );
  }

  Widget _chatPane(
    MobileSession session, {
    required bool thinking,
    required bool keyboard,
    required double topInset,
  }) {
    final connected = session.connection != null;
    final messages = _conversationRows(session.messages, session.inbox.notices);
    final welcome =
        messages.isEmpty && (!connected || session.questions.isEmpty);
    final scrollUnderHeader = messages.isNotEmpty && session.error == null;
    return Column(
      children: [
        if (!scrollUnderHeader) SizedBox(height: topInset),
        if (session.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: _FloatingErrorPill(
              message: session.error!,
              onRetry: connected ? session.sync : null,
            ),
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, bounds) => _chatContent(
              session,
              messages,
              thinking: thinking,
              welcome: welcome,
              keyboard: keyboard,
              bounds: bounds,
              listTopInset: scrollUnderHeader ? topInset : 0,
            ),
          ),
        ),
      ],
    );
  }

  Widget _chatContent(
    MobileSession session,
    List<Json> messages, {
    required bool thinking,
    required bool welcome,
    required bool keyboard,
    required BoxConstraints bounds,
    required double listTopInset,
  }) {
    final connected = session.connection != null;
    final inline = {
      for (final row in messages)
        if (row['question'] != null) row['question']['id'],
    };
    final pending = session.questions
        .where((q) => !inline.contains(q.id))
        .toList();
    final showTopics = welcome && !keyboard && bounds.maxHeight > 300;
    return Column(
      children: [
        Expanded(
          child: welcome && bounds.maxHeight < 170
              ? const SizedBox.shrink()
              : welcome
              ? const Align(
                  alignment: Alignment.bottomCenter,
                  child: _Greeting(),
                )
              : _buildChatBody(
                  session: session,
                  messages: messages,
                  thinking: thinking,
                  topInset: listTopInset,
                ),
        ),
        if (pending.isNotEmpty && connected)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: bounds.maxHeight * .38),
            child: SingleChildScrollView(
              child: QuestionCards(
                questions: pending,
                onAnswer: session.answerQuestion,
                onDismiss: session.dismissQuestion,
              ),
            ),
          ),
        Padding(
          key: const ValueKey('composer'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: ChatComposer(
            key: _composer,
            input: _input,
            focusNode: _focus,
            session: session,
            connection: session.connection,
            maxLines: bounds.maxHeight < 280 ? 2 : 4,
            showConnect: !connected && !keyboard && bounds.maxHeight >= 280,
            active: ModalRoute.isCurrentOf(context) ?? true,
            onSettings: _settings,
            onSent: _scrollAfterSend,
          ),
        ),
        if (showTopics) ...[
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            children: [
              _TopicButton(
                label: context.tr('聊聊今天'),
                icon: Icons.wb_sunny_outlined,
                onTap: () => _fillPrompt(context.tr('我想跟你聊聊今天发生的事。')),
              ),
              _TopicButton(
                label: context.tr('想想晚饭'),
                icon: Icons.rice_bowl_outlined,
                onTap: () => _fillPrompt(context.tr('今晚吃点什么好呢？')),
              ),
            ],
          ),
          const Spacer(),
        ],
      ],
    );
  }

  void _fillPrompt(String text) {
    _focus.requestFocus();
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Widget _buildChatBody({
    required MobileSession session,
    required List<Json> messages,
    required bool thinking,
    required double topInset,
  }) {
    return LayoutBuilder(
      builder: (context, layout) => ListView.builder(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(
          16,
          topInset + FadingPageHeader.feather,
          16,
          10,
        ),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: messages.length + (thinking ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == messages.length) {
            return const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: AssistantThinkingBubble(),
              ),
            );
          }
          final entry = messages[index];
          final prev = index > 0 ? messages[index - 1] : null;
          final stamp = _timestampHeader(context, entry, prev);
          final card = entry['_notice'] as DeviceNotice?;
          return Column(
            key: card != null && card.id == _targetId ? _cardKey : null,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (index == 0 && session.inbox.cursor != null)
                TextButton(
                  onPressed: () => session.inbox.refresh(more: true),
                  child: Text(context.tr('加载更早通知')),
                ),
              if (stamp != null) _TimestampDivider(label: stamp),
              if (card != null)
                NoticeCard(
                  key: ValueKey(card.id),
                  inbox: session.inbox,
                  notice: card,
                  offerPermission:
                      card.id == session.inbox.notices.firstOrNull?.id,
                )
              else if (entry['question'] case final Json question)
                QuestionCards(
                  key: ValueKey(question['id']),
                  questions: [PendingQuestion.fromJson(question)],
                  onAnswer: session.answerQuestion,
                  onDismiss: session.dismissQuestion,
                )
              else
                _Message(
                  entry: entry,
                  session: session,
                  maxWidth: layout.maxWidth,
                  onRetry: () => session.retry(entry),
                ),
            ],
          );
        },
      ),
    );
  }
}

// View-only rows never enter the outgoing queue or conversation history.
List<Json> _conversationRows(List<Json> messages, List<DeviceNotice> notices) {
  if (notices.isEmpty) return messages;
  final cards = notices.reversed.where((n) => n.inInbox).toList()
    ..sort((a, b) => a.created.compareTo(b.created));
  final result = <Json>[];
  int i = 0;
  void addCard(DeviceNotice item) => result.add({
    '_notice': item,
    'occurred_at': item.created.toIso8601String(),
  });
  for (final row in messages) {
    final at = _parseOccurredAt(row);
    while (i < cards.length && (at == null || cards[i].created.isBefore(at))) {
      addCard(cards[i++]);
    }
    result.add(row);
  }
  cards.skip(i).forEach(addCard);
  return result;
}

DateTime? _parseOccurredAt(Json entry) {
  final raw = entry['occurred_at'];
  if (raw is! String || raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toLocal();
}

String? _timestampHeader(BuildContext context, Json current, Json? previous) {
  final cur = _parseOccurredAt(current);
  if (cur == null) return null;
  if (previous != null) {
    final prev = _parseOccurredAt(previous);
    if (prev != null && cur.difference(prev).inMinutes.abs() < 5) {
      return null;
    }
  }
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(cur.year, cur.month, cur.day);
  final diffDays = today.difference(day).inDays;
  final hh = cur.hour.toString().padLeft(2, '0');
  final mm = cur.minute.toString().padLeft(2, '0');
  if (diffDays == 0) return '$hh:$mm';
  if (diffDays == 1) return context.tr('昨天 {0}:{1}', [hh, mm]);
  if (context.appLanguage == AppLanguage.english) {
    final date = cur.year == now.year
        ? DateFormat.MMMd('en')
        : DateFormat.yMMMd('en');
    return '${date.format(cur)} $hh:$mm';
  }
  if (cur.year == now.year) return '${cur.month}月${cur.day}日 $hh:$mm';
  return '${cur.year}年${cur.month}月${cur.day}日 $hh:$mm';
}

class _Greeting extends StatelessWidget {
  const _Greeting();
  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Text(
        context.tr('今天过得怎么样？'),
        style: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w600,
          letterSpacing: -.7,
        ),
      ),
    ),
  );
}

class _TimestampDivider extends StatelessWidget {
  const _TimestampDivider({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final atmo = AppAtmosphere.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 14),
      child: Center(
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: atmo.sectionHeader.withValues(alpha: 0.85),
          ),
        ),
      ),
    );
  }
}

class _ForYouEntry extends StatelessWidget {
  const _ForYouEntry({required this.unread, required this.onPressed});
  final bool unread;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          foregroundColor: colors.onSurface,
          minimumSize: const Size(48, 48),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.favorite_border_rounded, size: 20),
            const SizedBox(width: 7),
            Text(
              context.tr('为你'),
              semanticsLabel: unread
                  ? context.tr('为你，有未读资料')
                  : context.tr('为你'),
            ),
            if (unread) ...[
              const SizedBox(width: 4),
              ExcludeSemantics(child: Badge(backgroundColor: colors.primary)),
            ],
          ],
        ),
      ),
    );
  }
}

class _FloatingErrorPill extends StatelessWidget {
  const _FloatingErrorPill({required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GlassCard(
      radius: 20,
      color: colors.errorContainer.withValues(alpha: 0.92),
      borderColor: colors.error.withValues(alpha: 0.25),
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 17, color: colors.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: colors.onErrorContainer),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: colors.error,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: Text(context.tr('重试')),
            ),
        ],
      ),
    );
  }
}

class _TopicButton extends StatelessWidget {
  const _TopicButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.onSurfaceVariant,
        side: BorderSide(color: colors.outlineVariant),
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.entry,
    required this.session,
    required this.maxWidth,
    required this.onRetry,
  });
  final Json entry;
  final MobileSession session;
  final double maxWidth;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final user = entry['role'] == 'user';
    final errorLabel = switch (entry['status']) {
      'unsent' => context.tr('未确认送达'),
      'failed' => context.tr('处理失败'),
      'interrupted' => context.tr('已中断'),
      'missing' => context.tr('任务不存在'),
      _ => null,
    };

    final text = entry['text'] as String;

    return Padding(
      padding: EdgeInsets.only(bottom: user ? 14 : 16),
      child: Align(
        alignment: user ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: user ? maxWidth * 0.8 : maxWidth * 0.86,
          ),
          child: Column(
            crossAxisAlignment: user
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                label: user ? context.tr('你') : 'Purin',
                child: ChatBubble(
                  fromUser: user,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (user) ...[
                        for (final data
                            in (entry['images'] as List? ?? [])
                                .whereType<String>())
                          if (data.startsWith('data:image/jpeg;base64,'))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: _OutgoingImage(
                                  key: ValueKey(data),
                                  url: data,
                                ),
                              ),
                            ),
                        for (final doc
                            in (entry['documents'] as List? ?? [])
                                .whereType<Json>())
                          _DocumentName(name: doc['name'] as String),
                      ],
                      if (session.connection case final connection? when user)
                        for (final file
                            in (entry['files'] as List? ?? [])
                                .whereType<Json>())
                          if (file['content_type'] == 'image/jpeg' &&
                              file['id'] is String)
                            Padding(
                              padding: EdgeInsets.only(
                                bottom: text.trim().isNotEmpty ? 8 : 0,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: _ChatImage(
                                  key: ValueKey((connection, file['id'])),
                                  connection: connection,
                                  api: session.api,
                                  id: file['id'],
                                ),
                              ),
                            )
                          else if (file['name'] is String)
                            _DocumentName(name: file['name']),
                      if (text.trim().isNotEmpty) MarkdownContent(text),
                    ],
                  ),
                ),
              ),
              if (user && errorLabel != null)
                Padding(
                  padding: const EdgeInsets.only(top: 5, right: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        errorLabel,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (entry['status'] == 'unsent' &&
                          entry['job'] == null) ...[
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: onRetry,
                          child: Text(
                            context.tr('重试发送'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: colors.primary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OutgoingImage extends StatefulWidget {
  const _OutgoingImage({super.key, required this.url});
  final String url;

  @override
  State<_OutgoingImage> createState() => _OutgoingImageState();
}

class _OutgoingImageState extends State<_OutgoingImage> {
  late final bytes = UriData.parse(widget.url).contentAsBytes();

  @override
  Widget build(BuildContext context) => Image.memory(
    bytes,
    cacheWidth: 512,
    fit: BoxFit.contain,
    errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
  );
}

class _DocumentName extends StatelessWidget {
  const _DocumentName({required this.name});
  final String name;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.attach_file_rounded, size: 16),
        const SizedBox(width: 4),
        Flexible(
          child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      ],
    ),
  );
}

class _ChatImage extends StatefulWidget {
  const _ChatImage({
    super.key,
    required this.connection,
    required this.api,
    required this.id,
  });
  final Connection connection;
  final AgentApi api;
  final String id;
  @override
  State<_ChatImage> createState() => _ChatImageState();
}

class _ChatImageState extends State<_ChatImage> {
  late Future<Uint8List> image = widget.api.chatImage(
    widget.connection,
    widget.id,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: image,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() {
            image = widget.api.chatImage(widget.connection, widget.id);
          }),
          child: Text(context.tr('重新加载图片')),
        );
      }
      if (!snapshot.hasData) {
        return const SizedBox(
          height: 84,
          width: 140,
          child: Center(child: CupertinoActivityIndicator()),
        );
      }
      return Image.memory(
        snapshot.data!,
        height: 150,
        fit: BoxFit.contain,
        semanticLabel: context.tr('聊天图片'),
      );
    },
  );
}
