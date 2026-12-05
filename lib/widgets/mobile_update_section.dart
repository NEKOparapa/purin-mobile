import 'package:flutter/material.dart';

import '../data/app_updates.dart';
import '../l10n/app_language.dart';
import 'shared.dart';

class MobileUpdateSection extends StatelessWidget {
  const MobileUpdateSection({super.key, required this.updates});

  final MobileUpdates updates;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: updates,
    builder: (context, _) {
      final status = updates.status;
      final latest = updates.latest;
      final version = updates.version;
      final build = updates.build;
      final progress = updates.progress;
      final versionLabel = version == null
          ? context.tr('当前版本')
          : build == null
          ? context.tr('当前版本 {0}', [version])
          : context.tr('当前版本 {0}（构建 {1}）', [version, build]);
      final message = switch (status) {
        UpdateStatus.idle => null,
        UpdateStatus.checking => context.tr('正在检查更新…'),
        UpdateStatus.current => context.tr('已是最新版本。'),
        UpdateStatus.unpublished => context.tr(
          updates.isAndroid ? '暂无已发布的正式版。' : '当前 App Store 地区暂无此应用。',
        ),
        UpdateStatus.available => context.tr('可用版本 {0}', [latest]),
        UpdateStatus.downloading =>
          progress == null
              ? context.tr('正在下载安装包…')
              : context.tr('正在下载安装包，已完成 {0}%', [(progress * 100).round()]),
        UpdateStatus.permission => context.tr('请在系统设置中允许 Purin 安装应用，然后返回继续安装。'),
        UpdateStatus.ready => context.tr('安装包已就绪。'),
        UpdateStatus.opened => context.tr(
          updates.isAndroid ? '请在系统安装界面确认更新。' : '已打开 App Store。',
        ),
        UpdateStatus.error => context.tr(
          latest == null
              ? '检查更新失败，请稍后重试。'
              : updates.isAndroid
              ? '更新未完成，请重试。'
              : '无法打开 App Store，请重试。',
        ),
      };
      final action = switch (status) {
        UpdateStatus.checking || UpdateStatus.downloading => null,
        UpdateStatus.permission ||
        UpdateStatus.ready => ('继续安装', updates.update),
        UpdateStatus.opened => (
          updates.isAndroid ? '再次打开安装界面' : '打开 App Store',
          updates.update,
        ),
        UpdateStatus.error when latest != null => ('重试更新', updates.update),
        UpdateStatus.available => (
          updates.isAndroid ? '下载并安装' : '打开 App Store',
          updates.update,
        ),
        _ => ('检查更新', updates.check),
      };
      return SettingsSection(
        title: context.tr('版本更新'),
        children: [
          SettingsTile(title: versionLabel, subtitle: message),
          if (status == UpdateStatus.downloading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: LinearProgressIndicator(
                value: progress,
                semanticsLabel: context.tr('更新下载进度'),
              ),
            ),
          if (action != null)
            SettingsTile(
              title: context.tr(action.$1),
              showChevron: true,
              onTap: action.$2,
            ),
        ],
      );
    },
  );
}
