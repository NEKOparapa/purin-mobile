import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/device_inbox.dart';
import '../l10n/app_language.dart';

class NoticeCard extends StatefulWidget {
  const NoticeCard({
    super.key,
    required this.inbox,
    required this.notice,
    required this.offerPermission,
  });
  final DeviceInbox inbox;
  final DeviceNotice notice;
  final bool offerPermission;

  @override
  State<NoticeCard> createState() => _NoticeCardState();
}

class _NoticeCardState extends State<NoticeCard> {
  bool later = false, busy = false, failed = false;
  Future<void> _run(Future<void> Function() operation) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      await operation();
      if (mounted) setState(() => later = false);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _act(String action) =>
      _run(() => widget.inbox.act(widget.notice, action));

  @override
  Widget build(BuildContext context) {
    final item = widget.notice;
    final inbox = widget.inbox;
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final bell = Color(dark ? 0xffffc87f : 0xff9c550a);
    final time = DateFormat('HH:mm');
    final until = item.snoozedUntil;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    Widget action(
      String label,
      VoidCallback callback, {
      IconData? icon,
      bool primary = false,
    }) => TextButton(
      onPressed: busy ? null : callback,
      style: TextButton.styleFrom(
        foregroundColor: primary
            ? colors.onPrimaryContainer
            : colors.onSurfaceVariant,
        backgroundColor: primary ? colors.primaryContainer : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
          side: primary
              ? BorderSide.none
              : BorderSide(color: colors.outlineVariant),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 16), const SizedBox(width: 6)],
          Flexible(child: Text(label)),
        ],
      ),
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 395),
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.fromLTRB(17, 15, 17, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Color(dark ? 0xff524534 : 0xffe9e1d6)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(dark ? 0xff302920 : 0xfffff9ef),
              colors.surfaceContainerLowest,
            ],
            stops: const [0, .54],
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0d173f71),
              offset: Offset(0, 3),
              blurRadius: 14,
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.notifications_active_outlined,
                  size: 17,
                  color: bell,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    context.tr('日程提醒'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: bell,
                    ),
                  ),
                ),
                Text(time.format(item.created), style: muted),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              item.title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            if (item.body.isNotEmpty) ...[
              const SizedBox(height: 4),
              SelectableText(
                item.body,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 14,
                  height: 1.6,
                ),
              ),
            ],
            for (final file in item.files)
              action(
                file.name,
                () => _run(() async {
                  await inbox.save(item, file);
                }),
                icon: Icons.download_outlined,
              ),
            const SizedBox(height: 9),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (item.expired)
                  Text(context.tr('已过期'), style: muted)
                else if (item.reminded)
                  Text(context.tr('已再次提醒'), style: muted)
                else if (until != null || item.confirmed) ...[
                  Icon(Icons.done_all_rounded, size: 17, color: colors.primary),
                  Text(
                    until != null
                        ? context.tr('已改到 {0} 提醒', [time.format(until)])
                        : context.tr('已确认'),
                    style: muted,
                  ),
                  action(context.tr('撤销'), () => _act('undo')),
                ] else if (later) ...[
                  action(context.tr('10 分钟后'), () => _act('snooze10')),
                  action(context.tr('半小时后'), () => _act('snooze30')),
                  IconButton(
                    onPressed: busy
                        ? null
                        : () => setState(() => later = false),
                    tooltip: context.tr('取消改期'),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ] else ...[
                  action(
                    context.tr('知道了'),
                    () => _act('confirm'),
                    icon: Icons.check_rounded,
                    primary: true,
                  ),
                  action(
                    context.tr('稍后提醒'),
                    () => setState(() => later = true),
                    icon: Icons.schedule_rounded,
                  ),
                ],
              ],
            ),
            if (failed)
              Text(
                context.tr('操作失败，请重试。'),
                style: TextStyle(color: colors.error, fontSize: 13),
              ),
            if (widget.offerPermission &&
                inbox.supported &&
                inbox.allowed == false)
              TextButton(
                onPressed: () =>
                    _run(() => inbox.refreshPermission(request: true)),
                child: Text(context.tr('获取通知权限')),
              ),
          ],
        ),
      ),
    );
  }
}
