import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purin_mobile/data/app_updates.dart';
import 'package:purin_mobile/widgets/mobile_update_section.dart';

class _Updates extends MobileUpdates {
  _Updates() {
    status = UpdateStatus.current;
    version = '0.1.0';
    build = 1;
  }

  @override
  bool isAndroid = true;
  int checks = 0;
  int installs = 0;

  @override
  Future<void> check() async {
    checks++;
  }

  @override
  Future<void> update() async {
    installs++;
  }

  void show(UpdateStatus next) {
    status = next;
    notifyListeners();
  }
}

void main() {
  testWidgets('checking, continuing an install and retrying remain distinct', (
    tester,
  ) async {
    final updates = _Updates();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MobileUpdateSection(updates: updates)),
      ),
    );
    expect(find.text('当前版本 0.1.0（构建 1）'), findsOneWidget);
    await tester.tap(find.text('检查更新'));
    expect(updates.checks, 1);

    updates.latest = '0.1.1';
    updates.show(UpdateStatus.available);
    await tester.pump();
    expect(find.text('可用版本 0.1.1'), findsOneWidget);
    await tester.tap(find.text('下载并安装'));
    expect(updates.installs, 1);

    updates.show(UpdateStatus.permission);
    await tester.pump();
    expect(updates.installs, 1);
    await tester.tap(find.text('继续安装'));
    expect(updates.installs, 2);

    updates.show(UpdateStatus.error);
    await tester.pump();
    await tester.tap(find.text('重试更新'));
    expect(updates.installs, 3);
    expect(updates.checks, 1);

    updates.isAndroid = false;
    updates.show(UpdateStatus.available);
    await tester.pump();
    await tester.tap(find.text('打开 App Store'));
    expect(updates.installs, 4);
  });
}
