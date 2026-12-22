import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purin_mobile/data/agent_api.dart';
import 'package:purin_mobile/data/device_inbox.dart';
import 'package:purin_mobile/data/mobile_session.dart';
import 'package:purin_mobile/data/mobile_store.dart';
import 'package:purin_mobile/data/schedule.dart';
import 'package:purin_mobile/screens/chat_screen.dart';

class _PhoneInbox extends DeviceInbox {
  _PhoneInbox(super.api);
  @override
  bool get supported => true;
}

class _NoticeSession extends MobileSession {
  _NoticeSession(AgentApi api) : super(DeviceStore(), api);
  late final _inbox = _PhoneInbox(api);
  @override
  DeviceInbox get inbox => _inbox;
  @override
  final List<Json> messages = [
    {
      'id': 'm1',
      'role': 'user',
      'text': '录制前',
      'occurred_at': '2026-01-01T07:59:00Z',
    },
    {
      'id': 'm2',
      'role': 'assistant',
      'text': '录制后',
      'occurred_at': '2026-01-01T08:01:00Z',
    },
  ];
}

class _DraftSession extends MobileSession {
  _DraftSession(AgentApi api) : super(DeviceStore(), api);
  String? sent;
  List<Json> files = [];

  @override
  Future<void> send(
    String text, {
    List<String> images = const [],
    List<String> imageNames = const [],
    List<Json> documents = const [],
    Connection? expectedConnection,
  }) async {
    sent = text;
    files = documents;
  }
}

class _NoticeApi extends AgentApi {
  final files = <Json>[];
  int? linked;
  final uploads = <String>[];
  final notes = <Json>[];

  @override
  Future<Json> uploadChatFile(
    Connection conn,
    String name,
    Uint8List bytes, {
    Future<void>? cancel,
  }) async {
    uploads.add(utf8.decode(bytes));
    return {'name': name, 'id': 'upload1'};
  }

  bool read = false, archived = false, paused = false, seen = false;
  String? action;
  int revision = 1;
  Json get notice => {
    'id': 'n0',
    'title': '提交演示',
    'body': '打开录屏',
    'created_at': '2026-01-01T08:00:00Z',
    'read_at': read ? 'now' : null,
    'confirmed': action == 'confirm',
    'snoozed_until': action == 'snooze10' ? '2026-01-01T08:10:00Z' : null,
    'attachments': [],
  };

  @override
  Future<Json> request(Connection connection, String path, {Json? body}) async {
    if (path.startsWith('notifications?')) {
      return {
        'items': [notice],
        'next_cursor': null,
      };
    }
    if (path.startsWith('notifications/n0/')) {
      read = true;
      action = path.split('/').last;
      return notice;
    }
    if (path == 'for-you') {
      return {
        'materials': [
          {
            'id': 'a',
            'name': '演示脚本.md',
            'version': revision,
            'summary': '三个镜头',
            'created_at': '2026-01-01T08:00:00Z',
            'read': seen,
            'archived': archived,
          },
        ],
        'focuses': [
          {
            'id': 'f',
            'goal': '准备发布',
            'next_step': '检查清单',
            'status': paused ? 'paused' : 'active',
            'version': paused ? 2 : 1,
          },
        ],
        'enabled': true,
      };
    }
    switch (path) {
      case 'for-you/materials/a/annotations':
        final change = body?['change'] as Json?;
        switch (change?['action']) {
          case 'add':
            notes.add({
              'id': 'note',
              'text': change!['text'],
              'quote': change['quote'],
              'material_version': change['version'],
              'version': 1,
              'updated_at': '2026-01-01T08:00:00Z',
            });
          case 'edit':
            expect(change!['annotation_id'], 'note');
            expect(change['version'], 1);
            notes.single['text'] = change['text'];
            notes.single['version'] = 2;
          case 'delete':
            expect(change!['annotation_id'], 'note');
            expect(change['version'], 2);
            notes.clear();
        }
        return {'annotations': notes};
      case 'for-you/materials/a/read':
        seen = true;
        return {
          'content': revision == 1 ? '先对准镜头。' : '更新后的脚本。',
          'attachments': files,
          'version': revision,
        };
      case 'for-you/materials/a/chat-file':
        linked = body!['version'] as int;
        return {'name': '演示脚本.md', 'id': 'doc_${"b" * 64}'};
      case 'for-you/materials/a/archive':
        archived = true;
      case 'for-you/materials/a/restore':
        archived = false;
      case 'for-you/focuses/f/1/pause':
        paused = true;
      case 'for-you/focuses/f/2/resume':
        paused = false;
      default:
        throw StateError(path);
    }
    return {};
  }
}

Json _entry(String id, String title, DateTime at, {bool triggered = false}) => {
  'id': id,
  'title': title,
  'trigger_at': at.toUtc().toIso8601String(),
  'content': '日程内容',
  'action': 'notify_agent',
  'status': triggered ? 'triggered' : 'scheduled',
};

void main() {
  testWidgets('系统通知打开聊天卡片，确认、延后与撤销写回服务端', (tester) async {
    final api = _NoticeApi();
    final session = _NoticeSession(api);
    final conn = Connection('http://localhost', 'phone', 'test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var launch = true;
    messenger.setMockMethodCallHandler(noticeChannel, (call) async {
      if (call.method == 'takeOpen' && launch) {
        launch = false;
        return {'scope': conn.scope, 'id': 'n0'};
      }
      return call.method == 'status' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(noticeChannel, null));
    session.connection = conn;
    session.inbox.connect(conn);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: ChatScreen(session: session),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('打开录屏'), findsOneWidget);
    expect(find.text('为你'), findsOneWidget);
    expect(find.text('Purin'), findsOneWidget);
    expect(api.read, isTrue);
    final position = tester.getCenter(find.text('提交演示')).dy;
    expect(tester.getCenter(find.text('录制前')).dy, lessThan(position));
    expect(tester.getCenter(find.text('录制后')).dy, greaterThan(position));
    expect(session.messages, hasLength(2));
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    // The desktop changes this card without a new mobile notification.
    api.action = 'confirm';
    await session.inbox.refresh();
    await tester.pumpAndSettle();
    expect(find.text('已确认'), findsOneWidget);
    expect(find.text('知道了'), findsNothing);
    api.action = 'undo';
    await session.inbox.refresh();
    await tester.pumpAndSettle();
    expect(find.text('已确认'), findsNothing);
    await tap('知道了');
    expect(find.text('已确认'), findsOneWidget);
    await tap('撤销');
    await tap('稍后提醒');
    await tap('10 分钟后');
    expect(api.action, 'snooze10');
    expect(find.textContaining('已改到'), findsOneWidget);
  });

  testWidgets('关闭系统通知权限时，最新的聊天卡片提供原有授权入口', (tester) async {
    final session = _NoticeSession(_NoticeApi());
    final conn = Connection('http://localhost', 'phone', 'test');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var enabled = false;
    messenger.setMockMethodCallHandler(noticeChannel, (call) async {
      if (call.method == 'enable') enabled = true;
      if (call.method == 'enable' || call.method == 'status') return enabled;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(noticeChannel, null));
    session.connection = conn;
    session.inbox.connect(conn);
    addTearDown(session.dispose);
    await session.inbox.refresh();
    await tester.pumpWidget(MaterialApp(home: ChatScreen(session: session)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取通知权限'));
    await tester.pumpAndSettle();
    expect(enabled, isTrue);
    expect(find.text('获取通知权限'), findsNothing);
    expect(find.text('提交演示'), findsOneWidget);
  });

  testWidgets('资料归档、恢复和跟进操作独立于提醒，带到对话保留草稿', (tester) async {
    final api = _NoticeApi();
    final session = _DraftSession(api)..ready = true;
    final conn = Connection('http://localhost', 'phone', 'test');
    session.connection = conn;
    session.forYou.connect(conn);
    addTearDown(session.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: ChatScreen(session: session)));
    Future<void> tap(String text) async {
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    await tester.enterText(find.byType(TextField), '原有草稿');
    await tap('为你');
    expect(find.text('提交演示'), findsNothing);
    expect(tester.getCenter(find.byTooltip('归档')).dx, greaterThan(265));
    final backPosition = tester.getCenter(find.byTooltip('返回对话'));
    await tap('演示脚本');
    expect(api.seen, isTrue);
    expect(find.text('为你'), findsNothing);
    final back = find.byTooltip('返回列表');
    expect(tester.getCenter(back), backPosition);
    final fileTop = tester.getTopLeft(find.textContaining('演示脚本.md')).dy;
    expect(fileTop - tester.getBottomLeft(back).dy, inInclusiveRange(0, 24));
    expect(find.text('先对准镜头。'), findsOneWidget);
    final bring = tester.getCenter(find.text('带到对话'));
    final annotate = tester.getCenter(find.text('批注'));
    expect(annotate.dx, greaterThan(bring.dx));
    expect(annotate.dy, closeTo(bring.dy, 1));
    expect(tester.getCenter(find.text('归档')).dy, closeTo(bring.dy, 1));
    api.revision++;
    await session.forYou.refresh();
    await tester.pumpAndSettle();
    expect(find.text('更新后的脚本。'), findsOneWidget);
    expect(find.text('先对准镜头。'), findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, '归档'));
    await tester.pumpAndSettle();
    expect(find.text('演示脚本'), findsNothing);
    await tester.tap(find.byTooltip('归档'));
    await tester.pumpAndSettle();
    await tap('演示脚本');
    expect(find.text('已归档'), findsNothing);
    expect(find.text('批注'), findsOneWidget);
    await tester.tap(find.byTooltip('返回列表'));
    await tester.pumpAndSettle();
    expect(find.text('已归档'), findsOneWidget);
    await tap('演示脚本');
    await tap('移回已备好');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap('准备发布');
    expect(find.text('批注'), findsNothing);
    await tap('暂停跟进');
    expect(api.paused, isTrue);
    await tap('恢复跟进');
    expect(api.paused, isFalse);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap('演示脚本');
    await tap('带到对话');
    final input = find.byType(TextField);
    final remove = find.byTooltip('移除 演示脚本.md');
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(input).controller!.text, '原有草稿');
    expect(find.text('更新后的脚本。'), findsNothing);
    expect(find.text('三个镜头'), findsOneWidget);
    expect(
      tester.getCenter(find.text('演示脚本')).dy,
      lessThan(tester.getTopLeft(input).dy),
    );
    expect(session.messages, isEmpty);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('三个镜头'), findsNothing);
    expect(tester.widget<TextField>(input).controller!.text, '原有草稿');
    for (var i = 0; i < 2; i++) {
      await tap('为你');
      await tap('演示脚本');
      await tap('带到对话');
    }
    expect(remove, findsOneWidget);
    expect(api.uploads, isEmpty);
    expect(session.sent, isNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 296);
    await tester.enterText(input, '原有草稿，如何拍摄？');
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(input).dy, lessThan(720 - 296));
    await tester.tap(find.byTooltip('发送消息'));
    await tester.pumpAndSettle();
    expect(api.uploads, ['更新后的脚本。']);
    expect(session.sent, '原有草稿，如何拍摄？');
    expect(session.files.single['name'], '演示脚本.md');
    expect(remove, findsNothing);
  });

  testWidgets('资料详情展示可下载的视频和压缩包，聊天只传资料引用', (tester) async {
    final api = _NoticeApi();
    api.files.addAll([
      {'id': 'a' * 32, 'name': '演示.mp4', 'size': 104857600, 'sha256': 'a' * 64},
      {
        'id': 'b' * 32,
        'name': '压缩包.zip',
        'size': 1073741824,
        'sha256': 'b' * 64,
      },
    ]);
    final session = _DraftSession(api)..ready = true;
    final conn = Connection('http://localhost', 'phone', 'test');
    session.connection = conn;
    session.forYou.connect(conn);
    addTearDown(session.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: ChatScreen(session: session)));
    for (final text in ['为你', '演示脚本']) {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }
    expect(find.text('下载'), findsNWidgets(2));
    expect(find.text('100 MiB'), findsOneWidget);
    expect(find.text('1 GiB'), findsOneWidget);
    await tester.tap(find.text('带到对话'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 个附件'), findsOneWidget);
    expect(api.linked, isNull);
    await tester.enterText(find.byType(TextField), '视频多久？');
    await tester.tap(find.byTooltip('发送消息'));
    await tester.pumpAndSettle();
    expect(api.linked, 1);
    expect(session.files.single['name'], '演示脚本.md');
    expect(session.sent, '视频多久？');
    expect(api.uploads, isEmpty);
  });

  testWidgets('资料批注可直接新增、重新打开、编辑和删除', (tester) async {
    final api = _NoticeApi();
    final session = MobileSession(DeviceStore(), api);
    final conn = Connection('http://localhost', 'phone', 'test');
    session.connection = conn;
    session.forYou.connect(conn);
    addTearDown(session.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 720);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: ChatScreen(session: session)));
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('为你'));
    await tap(find.text('演示脚本'));
    await tap(find.text('批注'));
    await tester.enterText(find.byType(TextField).last, '补光');
    await tester.pumpAndSettle();
    await tap(find.text('保存批注'));
    expect(api.notes.single['quote'], '');
    expect(api.notes.single['material_version'], 1);
    await tap(find.byTooltip('关闭'));
    await tap(find.text('批注'));
    expect(find.text('补光'), findsOneWidget);
    await tap(find.byTooltip('编辑批注'));
    await tester.enterText(find.byType(TextField).last, '加柔光灯');
    await tester.pumpAndSettle();
    await tap(find.text('保存批注'));
    expect(find.text('加柔光灯'), findsOneWidget);
    await tap(find.byTooltip('删除批注'));
    await tap(find.text('删除'));
    expect(api.notes, isEmpty);
    expect(api.uploads, isEmpty);
    expect(find.text('加柔光灯'), findsNothing);
    await tap(find.byTooltip('关闭'));
    await tester.longPress(find.text('先对准镜头。'));
    await tester.pumpAndSettle();
    await tap(find.text('批注'));
    await tester.enterText(find.byType(TextField).last, '查一下对焦距离');
    await tester.pumpAndSettle();
    await tap(find.text('保存批注'));
    expect(api.notes.single['quote'], isNotEmpty);
    expect('先对准镜头。', contains(api.notes.single['quote']));
  });

  testWidgets('为你可分类、搜索摘要和下一步，返回列表保留筛选并且不误标已读', (tester) async {
    final api = _NoticeApi();
    final session = MobileSession(DeviceStore(), api);
    final conn = Connection('http://localhost', 'phone', 'test');
    session.connection = conn;
    session.forYou.connect(conn);
    addTearDown(session.dispose);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: ChatScreen(session: session)));
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.text('为你'));
    expect(find.textContaining('份资料已备好'), findsNothing);
    await tap(find.text('资料'));
    expect(find.text('演示脚本'), findsOneWidget);
    expect(find.text('准备发布'), findsNothing);
    await tap(find.byTooltip('搜索资料'));
    await tester.enterText(find.byType(TextField), '镜头');
    await tester.pumpAndSettle();
    expect(find.text('演示脚本'), findsOneWidget);
    expect(api.seen, isFalse);
    await tester.enterText(find.byType(TextField), '发布');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的内容'), findsOneWidget);
    await tap(find.byTooltip('清除搜索'));
    expect(find.text('演示脚本'), findsOneWidget);
    await tap(find.text('取消'));
    await tap(find.text('跟进'));
    expect(find.text('演示脚本'), findsNothing);
    await tap(find.byTooltip('搜索跟进事项'));
    await tester.enterText(find.byType(TextField), '清单');
    await tester.pumpAndSettle();
    await tap(find.text('准备发布'));
    expect(find.text('暂停跟进'), findsOneWidget);
    expect(find.text('为你'), findsNothing);
    await tap(find.byTooltip('返回列表'));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '清单',
    );
    await tap(find.text('取消'));
    await tap(find.byTooltip('归档'));
    expect(find.byTooltip('搜索归档资料'), findsOneWidget);
    expect(find.text('还没有归档的资料。'), findsOneWidget);
    await tap(find.byTooltip('返回为你'));
    expect(find.text('演示脚本'), findsNothing);
    await tap(find.text('为你'));
    expect(find.text('演示脚本'), findsOneWidget);
    expect(find.text('准备发布'), findsOneWidget);
  });

  test('缺少时区的日程时间不可当作手机本地时间', () {
    expect(
      () => ScheduleEntry.fromJson({
        ..._entry('x', '测试', DateTime.now()),
        'trigger_at': '2026-01-01T18:00:00',
      }),
      throwsFormatException,
    );
  });
}
