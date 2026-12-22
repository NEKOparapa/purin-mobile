import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purin_mobile/data/agent_api.dart';
import 'package:purin_mobile/data/chat_history.dart';
import 'package:purin_mobile/data/mobile_session.dart';
import 'package:purin_mobile/data/mobile_store.dart';
import 'package:purin_mobile/screens/chat_screen.dart';
import 'package:purin_mobile/screens/connection_screen.dart';
import 'package:purin_mobile/screens/for_you_screen.dart';
import 'package:purin_mobile/widgets/app_theme.dart';
import 'package:purin_mobile/widgets/chat_bubble.dart';
import 'package:purin_mobile/widgets/mascot_island.dart';
import 'package:purin_mobile/widgets/shared.dart';

class _Session extends MobileSession {
  _Session([AgentApi? api]) : super(DeviceStore(), api ?? AgentApi()) {
    ready = true;
    installation = 'test-installation';
    connection = Connection('http://localhost', 'phone', 'test');
  }

  @override
  final List<Json> messages = [];
  void refreshForTest() => notifyListeners();
  @override
  bool chatHistoryLoaded = false;

  @override
  Future<void> send(
    String text, {
    List<String> images = const [],
    List<String> imageNames = const [],
    List<Json> documents = const [],
    Connection? expectedConnection,
  }) async => add('user', text, status: 'queued');

  @override
  Future<void> setTheme(ThemeMode mode) async => themeMode.value = mode;

  void add(String role, String text, {String? status}) {
    messages.add({
      'id': 'm${messages.length}',
      'role': role,
      'text': text,
      'status': status,
    });
    chatHistoryLoaded = true;
    notifyListeners();
  }
}

Future<_Session> _openChat(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.android,
  bool connected = true,
  bool animate = false,
  AgentApi? api,
}) async {
  final session = _Session(api);
  if (!connected) session.connection = null;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 680);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: terminalTheme(lightColors).copyWith(platform: platform),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: !animate),
        child: child!,
      ),
      home: ChatScreen(session: session),
    ),
  );
  return session;
}

Finder _pose(String name) =>
    find.image(AssetImage('assets/mascot/$name-still.webp'));

class _IslandApi extends AgentApi {
  final ranges = <Uri>[];
  @override
  Future<Json> request(Connection connection, String path, {Json? body}) async {
    final uri = Uri.parse(path);
    ranges.add(uri);
    final now = DateTime.now();
    Json entry(String id, int hour, {bool notice = false, int offset = 0}) {
      final at = DateTime(
        now.year,
        now.month,
        now.day + offset,
        hour,
      ).toUtc().toIso8601String();
      return {
        'id': id,
        'trigger_at': at,
        'action': 'notify_agent',
        'status': 'scheduled',
        'title': id,
        if (notice)
          'notification': {
            'id': 'n1',
            'title': '取件提醒',
            'body': '快递已到',
            'notify_at': at,
            'attachments': [],
          },
      };
    }

    return {
      'items': uri.queryParameters.containsKey('cursor')
          ? [entry('设计讨论', 14), entry('明日事项', 11, offset: 1)]
          : [entry('通知', 9, notice: true)],
      'next_cursor': uri.queryParameters.containsKey('cursor') ? null : 'next',
    };
  }
}

class _PagedQuestions extends AgentApi {
  bool answered = false;
  @override
  Future<Json> request(Connection connection, String path, {Json? body}) async {
    if (path.endsWith('cursor=older')) {
      return {
        'items': [
          {
            'id': 'q',
            'role': 'assistant',
            'text': 'Q',
            'question': {'status': answered ? 'answered' : 'pending'},
          },
        ],
        'next_cursor': null,
      };
    }
    return {
      'items': [
        {'id': 'a', 'role': 'user', 'text': 'A'},
      ],
      'question_revision': answered ? 1 : 0,
      'next_cursor': 'older',
    };
  }
}

class _AnswerApi extends AgentApi {
  final posted = Completer<Json>();
  final item = <String, dynamic>{
    'id': 'q1',
    'title': '串口',
    'question': '解决了吗？',
    'status': 'answered',
    'options': ['没有', '解决了'],
    'selected_options': ['没有'],
  };
  int refreshes = 0;
  @override
  Future<Json> request(Connection connection, String path, {Json? body}) async {
    if (path == 'questions/q1/answer') {
      expect(body, {
        'selected_options': ['没有'],
        'answer_text': '换了线',
      });
      return posted.future;
    }
    expectSync(path, 'history?view=dialogue&limit=100');
    refreshes++;
    return {
      'items': [
        if (refreshes > 1) {'id': 'out', 'text': '收到', 'role': 'assistant'},
        {
          'id': 'evt',
          'role': 'user',
          'text': '没有\n换了线',
          'answer_to': 'q1',
          'answer_status': refreshes > 1 ? 'completed' : 'running',
        },
        {'id': 'q1', 'role': 'assistant', 'question': item, 'text': '解决了吗？'},
      ],
      'next_cursor': null,
    };
  }
}

void main() {
  test('手机同步另一台设备处理过的旧页提问', () async {
    final api = _PagedQuestions();
    final history = ChatHistory();
    final conn = Connection('http://localhost', 'phone', 'test');
    expect(
      (await history.read(api, conn)).first['question']['status'],
      'pending',
    );
    api.answered = true;
    expect(
      (await history.read(api, conn)).first['question']['status'],
      'answered',
    );
  });
  testWidgets('提问回答即时显示并合并到聊天，收到回复后停止快速刷新', (tester) async {
    final api = _AnswerApi();
    final session = MobileSession(DeviceStore(), api)
      ..ready = true
      ..installation = 'test'
      ..connection = Connection('http://localhost', 'phone', 'test');
    addTearDown(session.dispose);
    final submission = session.answerQuestion(
      'q1',
      selectedOptions: ['没有'],
      answerText: '换了线',
    );
    expect(session.messages.single['text'], '没有\n换了线');
    expect(session.messages.single['status'], 'sending');
    api.posted.complete(api.item);
    await submission;
    await tester.pump();
    expect(session.messages.length, 2);
    expect(session.messages.last['status'], 'running');
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.refreshes, 2);
    await tester.pump();
    expect(session.messages.map((m) => m['text']), ['解决了吗？', '没有\n换了线', '收到']);
    await tester.pump(const Duration(seconds: 2));
    expect(api.refreshes, 2);
  });

  testWidgets('已回答的卡片保留原问题和选项，不再允许提交', (tester) async {
    final session = await _openChat(tester);
    session.messages.add({
      'id': 'q1',
      'role': 'assistant',
      'text': '解决了吗？',
      'question': _AnswerApi().item,
    });
    session.chatHistoryLoaded = true;
    session.refreshForTest();
    await tester.pump();
    expect(find.text('已回答'), findsOneWidget);
    expect(find.text('解决了吗？'), findsOneWidget);
    expect(find.text('提交'), findsNothing);
  });

  testWidgets(
    'Android 系统胶囊沿用同一会话更新今日摘要，点系统卡片恢复聊天并清理通知',
    (tester) async {
      const channel = MethodChannel('dev.purin/island');
      final calls = <MethodCall>[];
      final promotion = Completer<String>();
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'fold') return promotion.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _openChat(tester, api: _IslandApi());
      await tester.enterText(find.byType(TextField), '原草稿');
      await tester.tap(find.text('Purin'));
      final head = find.image(
        const AssetImage('assets/mascot/island-head@3x.png'),
      );
      void expectOriginalFrame() {
        expect(find.text('Purin'), findsOneWidget);
        expect(find.byType(ForYouScreen), findsNothing);
        expect(head, findsNothing);
        expect(find.byIcon(Icons.bedtime_outlined), findsNothing);
      }

      await tester.pump();
      expectOriginalFrame();
      await tester.pump(const Duration(milliseconds: 80));
      expectOriginalFrame();
      promotion.complete('promoted');
      await tester.pumpAndSettle();
      expectOriginalFrame();
      final owner = calls
          .singleWhere((c) => c.method == 'fold')
          .arguments['owner'];
      final summary = calls.lastWhere((c) => c.method == 'set').arguments;
      expect(summary['owner'], owner);
      expect(summary['lines'].join(' '), contains('取件提醒'));
      expect(summary['lines'].join(' '), contains('设计讨论'));
      await messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('openChat')),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '原草稿',
      );
      expect(calls.last.method, 'clear');
      expect(calls.last.arguments, owner);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets(
      '${platform.name} 头像收起、胶囊显示今日通知和安排，再点返回原草稿',
      (tester) async {
        if (platform == TargetPlatform.android) {
          const channel = MethodChannel('dev.purin/island');
          final messenger = tester.binding.defaultBinaryMessenger;
          messenger.setMockMethodCallHandler(
            channel,
            (call) async => call.method == 'fold' ? 'notPromoted' : null,
          );
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        }
        final api = _IslandApi();
        final session = await _openChat(
          tester,
          api: api,
          platform: platform,
          animate: true,
        );
        session.add('user', '看看今天', status: 'queued');
        await tester.pump();
        await tester.enterText(find.byType(TextField), '未发送的草稿');
        await tester.tap(find.text('Purin'));
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        final island = find.byType(MascotIsland);
        final head = find.image(
          const AssetImage('assets/mascot/island-head@3x.png'),
        );
        expect(head, findsOneWidget);
        expect(
          find.descendant(
            of: island,
            matching: find.byIcon(Icons.more_horiz_rounded),
          ),
          findsOneWidget,
        );
        expect(find.text('今日通知与安排'), findsNothing);
        session.add('assistant', '安排已整理好');
        await tester.pump();
        expect(find.byIcon(Icons.mark_email_unread_outlined), findsOneWidget);
        await tester.tap(
          find.descendant(of: island, matching: find.byType(InkWell)).first,
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.takeException(), isNull);
        expect(head, findsNothing);
        expect(
          find.descendant(
            of: island,
            matching: find.byIcon(Icons.mark_email_unread_outlined),
          ),
          findsNothing,
        );
        for (final title in ['今日通知与安排', '取件提醒', '快递已到', '设计讨论']) {
          expect(
            find.descendant(of: island, matching: find.text(title)),
            findsOneWidget,
          );
        }
        expect(
          find.descendant(of: island, matching: find.text('明日事项')),
          findsNothing,
        );
        final day = DateUtils.dateOnly(DateTime.now());
        expect(
          api.ranges.any(
            (u) =>
                u.queryParameters['start'] == day.toUtc().toIso8601String() &&
                u.queryParameters['end'] ==
                    DateTime(
                      day.year,
                      day.month,
                      day.day + 1,
                    ).toUtc().toIso8601String() &&
                u.queryParameters['include_notifications'] == '1' &&
                u.queryParameters['cursor'] == 'next',
          ),
          isTrue,
        );
        await tester.tap(find.text('今日通知与安排'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));
        expect(island, findsNothing);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '未发送的草稿',
        );
        expect(find.text('安排已整理好'), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
  testWidgets('为你和归档共用左上角返回图标，回到聊天后保留草稿', (tester) async {
    final session = await _openChat(tester, animate: true);
    session.add('assistant', '散步吗？');
    await tester.pump();
    expect(find.byTooltip('搜索对话'), findsNothing);
    expect(find.byTooltip('更多'), findsNothing);
    expect(find.byIcon(Icons.settings_outlined), findsNothing);
    expect(find.byType(Settings2Icon), findsOneWidget);
    final editor = find.byType(TextField);
    await tester.enterText(editor, '周末');
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pump();
    await tester.tap(find.byTooltip('设置'));
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
    expect(find.byType(ConnectionScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.widget<TextField>(editor).controller!.text, '周末');
    await tester.tap(find.text('为你'));
    await tester.pumpAndSettle();
    expect(find.byType(ForYouScreen), findsOneWidget);
    expect(find.byType(Settings2Icon), findsNothing);
    expect(find.byTooltip('设置'), findsNothing);
    expect(find.text('归档'), findsNothing);
    expect(find.byIcon(Icons.archive_outlined), findsOneWidget);
    expect(find.byTooltip('归档'), findsOneWidget);
    expect(find.text('对话'), findsNothing);
    expect(find.byIcon(Icons.chevron_left_rounded), findsOneWidget);
    expect(
      tester.getCenter(find.byTooltip('归档')).dy,
      closeTo(tester.getCenter(find.byTooltip('返回对话')).dy, 1),
    );
    await tester.tap(find.byTooltip('归档'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(680, 360);
    await tester.pumpAndSettle();
    expect(find.text('返回'), findsNothing);
    expect(find.byTooltip('返回对话'), findsNothing);
    expect(find.byType(Settings2Icon), findsNothing);
    await tester.tap(find.byTooltip('返回为你'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('归档'), findsOneWidget);
    await tester.tap(find.byTooltip('返回对话'));
    await tester.pumpAndSettle();
    expect(find.byType(Settings2Icon), findsOneWidget);
    expect(tester.widget<TextField>(editor).controller!.text, '周末');
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('${platform.name} 输入区按可用宽度和换行切换，保留输入法状态', (tester) async {
      final session = await _openChat(tester, platform: platform);
      final field = find.byType(TextField);
      final editor = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      final initialState = tester.state<EditableTextState>(editor);
      final controller = tester.widget<TextField>(field).controller!;

      void checkLayout({required bool expanded}) {
        final text = tester.getRect(field);
        final attach = tester.getRect(find.byTooltip('添加附件'));
        final mic = tester.getRect(find.byTooltip('语音输入'));
        final send = tester.getRect(find.byTooltip('发送消息'));
        expect(attach.center.dy, closeTo(mic.center.dy, .01));
        expect(attach.center.dy, closeTo(send.center.dy, .01));
        if (expanded) {
          expect(text.bottom, lessThanOrEqualTo(attach.top));
          expect(text.left, lessThanOrEqualTo(attach.left));
          expect(text.right, greaterThanOrEqualTo(send.right));
        } else {
          expect(text.center.dy, closeTo(attach.center.dy, .01));
          expect(text.left, greaterThanOrEqualTo(attach.right));
          expect(text.right, lessThanOrEqualTo(mic.left));
        }
        expect(tester.state<EditableTextState>(editor), same(initialState));
      }

      checkLayout(expanded: false);
      await tester.enterText(field, '你好');
      tester.view.viewInsets = const FakeViewPadding(bottom: 290);
      await tester.pump();
      checkLayout(expanded: false);

      const draft = TextEditingValue(
        text: '今天天气很好，我们一起去散步吧。🙂',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      );
      tester.testTextInput.updateEditingValue(draft);
      await tester.pump();
      checkLayout(expanded: true);
      tester.view.physicalSize = const Size(760, 680);
      await tester.pump();
      checkLayout(expanded: false);
      expect(controller.value, draft);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      tester.view.physicalSize = const Size(360, 680);
      await tester.pump();
      checkLayout(expanded: true);
      expect(controller.value, draft);

      await tester.enterText(field, '短');
      await tester.pump();
      checkLayout(expanded: false);
      await tester.enterText(field, '123456');
      await tester.pump();
      checkLayout(expanded: false);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      await tester.pump();
      checkLayout(expanded: true);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.pump();
      checkLayout(expanded: false);
      await tester.enterText(field, '甲\u2028乙');
      await tester.pump();
      checkLayout(expanded: true);
      final twoLines = tester.getSize(field).height;
      await tester.enterText(field, '甲\n乙\n丙\n丁\n戊');
      await tester.pump();
      expect(tester.getSize(field).height, greaterThan(twoLines));
      tester.view.physicalSize = const Size(760, 360);
      tester.view.viewInsets = const FakeViewPadding(bottom: 205);
      await tester.pump();
      checkLayout(expanded: true);
      expect(tester.getSize(field).height, lessThanOrEqualTo(twoLines));
      await tester.enterText(field, '短\n');
      await tester.pump();
      checkLayout(expanded: true);
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pump();
      expect(session.messages.last['text'], '短\n');
      expect(controller.text, isEmpty);
      checkLayout(expanded: false);
    });
  }

  testWidgets('话题草稿在键盘展开、收起和切换页面后保留', (tester) async {
    await _openChat(tester, connected: false);
    expect(find.text('今天过得怎么样？'), findsOneWidget);
    expect(_pose('idle'), findsOneWidget);
    await tester.tap(find.text('想想晚饭'));
    await tester.pump();
    final field = find.byType(TextField);
    final original = tester.widget<TextField>(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    await tester.pump();
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    expect(
      tester.widget<TextField>(field).controller,
      same(original.controller),
    );
    expect(original.controller!.text, '今晚吃点什么好呢？');
    expect(find.text('想想晚饭'), findsNothing);
    expect(tester.getBottomRight(field).dy, lessThanOrEqualTo(390));
    expect(
      tester.getTopLeft(field).dx,
      greaterThanOrEqualTo(tester.getTopRight(find.byTooltip('添加附件')).dx),
    );
    expect(
      tester.getTopRight(field).dx,
      lessThanOrEqualTo(tester.getTopLeft(find.byTooltip('语音输入')).dx),
    );
    tester.view.resetViewInsets();
    await tester.pump();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectionScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ConnectionScreen),
        matching: find.byType(Divider),
      ),
      findsOneWidget,
    );
    expect(find.text('记忆'), findsNothing);
    expect(find.text('通知'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('为你'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('归档'), findsOneWidget);
    expect(find.text('打开连接设置'), findsOneWidget);
    await tester.tap(find.byTooltip('返回对话'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(field).controller,
      same(original.controller),
    );
    await tester.tap(find.text('为你'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, '今晚吃点什么好呢？');
  });

  testWidgets('iOS 可从设置的通用分组进入记忆页', (tester) async {
    await _openChat(tester, platform: TargetPlatform.iOS);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.byType(ConnectionScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ConnectionScreen),
        matching: find.byType(Divider),
      ),
      findsNWidgets(2),
    );
    await tester.ensureVisible(find.text('记忆'));
    await tester.tap(find.text('应用设置'));
    await tester.pumpAndSettle();
    expect(find.text('界面主题'), findsOneWidget);
    expect(find.text('跟随系统'), findsNothing);
    expect(find.text('始终使用明亮通透的云雾浅色背景与毛玻璃卡片表面。'), findsOneWidget);
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    expect(find.text('始终使用柔和低眩光的夜空深色背景与深色卡片表面。'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('设备配对'));
    await tester.pumpAndSettle();
    expect(find.text('当前连接'), findsOneWidget);
    await tester.tap(find.text('编辑连接'));
    await tester.pumpAndSettle();
    expect(find.text('服务与凭据'), findsOneWidget);
    await tester.tap(find.text('配对链接'));
    await tester.pumpAndSettle();
    expect(find.text('扫码配对'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('当前连接'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('记忆'));
    await tester.pumpAndSettle();
    expect(find.text('示例记忆'), findsOneWidget);
  });

  testWidgets('发送和等待时不显示用户消息状态，未送达时仍提供重试', (tester) async {
    final session = await _openChat(tester);
    session.add('user', '测试消息', status: 'sending');
    for (final status in ['sending', 'queued', 'running']) {
      session.messages.last['status'] = status;
      session.refreshForTest();
      await tester.pump();
      expect(find.text('测试消息'), findsOneWidget);
      expect(find.text('正在发送'), findsNothing);
      expect(find.text('已排队'), findsNothing);
      expect(find.text('处理中'), findsNothing);
      expect(find.byType(AssistantThinkingBubble), findsOneWidget);
    }
    session.messages.last['status'] = 'unsent';
    session.refreshForTest();
    await tester.pump();
    expect(find.byType(AssistantThinkingBubble), findsNothing);
    expect(find.text('未确认送达'), findsOneWidget);
    expect(find.text('重试发送'), findsOneWidget);
  });

  testWidgets('新回复触发发言并保留对话历史', (tester) async {
    final session = await _openChat(tester);
    session.add('assistant', '之前的消息');
    await tester.pump();
    expect(_pose('idle'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '晚餐吃什么？');
    await tester.pump();
    expect(_pose('listening'), findsOneWidget);
    await tester.tap(find.byTooltip('发送消息'));
    await tester.pump();
    expect(_pose('thinking'), findsOneWidget);
    expect(find.byType(AssistantThinkingBubble), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(AssistantThinkingBubble)).dx,
      lessThan(tester.getTopLeft(find.text('晚餐吃什么？')).dx),
    );
    expect(find.text('今天过得怎么样？'), findsNothing);
    session.add('assistant', '来一碗热汤面吧。');
    await tester.pump();
    expect(_pose('speaking'), findsOneWidget);
    expect(find.byType(AssistantThinkingBubble), findsNothing);
    expect(
      tester.getTopLeft(find.text('来一碗热汤面吧。')).dx,
      lessThan(tester.getTopLeft(find.text('晚餐吃什么？')).dx),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(_pose('idle'), findsOneWidget);
    expect(find.text('之前的消息'), findsOneWidget);
  });
}
