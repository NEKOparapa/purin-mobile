import 'package:flutter/material.dart';

import '../data/for_you.dart';
import '../data/material_download.dart';
import '../l10n/app_language.dart';

class MaterialDownloads extends StatelessWidget {
  const MaterialDownloads({
    super.key,
    required this.feed,
    required this.materialId,
    required this.files,
  });
  final ForYouFeed feed;
  final String materialId;
  final List<MaterialFile> files;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 22),
      const Divider(),
      const SizedBox(height: 8),
      Text(
        '${context.tr("附件")} · ${files.length}',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      for (final item in files) _FileRow(feed.download(materialId, item)),
    ],
  );
}

class _FileRow extends StatelessWidget {
  const _FileRow(this.download);
  final MaterialDownload download;
  String _size(int bytes) {
    var value = bytes.toDouble();
    const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
    var i = 0;
    while (value >= 1024 && i < units.length - 1) {
      value /= 1024;
      i++;
    }
    return '${value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1)} ${units[i]}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: download,
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final file = download.file;
      final icon = switch (file.name.split('.').last.toLowerCase()) {
        'mp4' || 'mkv' || 'mov' || 'webm' || 'avi' => Icons.movie_outlined,
        '7z' || 'zip' || 'rar' || 'gz' || 'tar' => Icons.folder_zip_outlined,
        _ => Icons.description_outlined,
      };
      final state = download.state;
      final fraction = file.size == 0 ? 0.0 : download.received / file.size;
      final message = switch (state) {
        TransferState.running => '${(fraction * 100).floor()}%',
        TransferState.verifying => context.tr('正在校验…'),
        TransferState.saving => context.tr('保存中…'),
        TransferState.paused => context.tr('已暂停'),
        TransferState.failed => context.tr('下载失败，请重试'),
        TransferState.saved => context.tr('已保存'),
        _ => '',
      };
      final action = switch (state) {
        TransferState.running => '暂停',
        TransferState.paused => '继续下载',
        TransferState.failed => '重试',
        TransferState.saved => '再次下载',
        _ => '下载',
      };
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.fromLTRB(12, 10, 2, 10),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(icon, size: 21, color: colors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      _size(file.size),
                      message,
                    ].where((s) => s.isNotEmpty).join(' · '),
                    style: TextStyle(
                      fontSize: 12,
                      color: state == TransferState.failed
                          ? colors.error
                          : colors.onSurfaceVariant,
                    ),
                  ),
                  if (state == TransferState.running ||
                      state == TransferState.paused) ...[
                    const SizedBox(height: 5),
                    LinearProgressIndicator(value: fraction),
                  ],
                ],
              ),
            ),
            if (state == TransferState.verifying ||
                state == TransferState.saving)
              const Padding(
                padding: EdgeInsets.all(14),
                child: SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              TextButton(
                onPressed: state == TransferState.running
                    ? download.pause
                    : download.start,
                child: Text(context.tr(action)),
              ),
          ],
        ),
      );
    },
  );
}
