import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_language.dart';

class MarkdownContent extends StatelessWidget {
  const MarkdownContent(
    this.text, {
    super.key,
    this.article = false,
    this.onSelection,
  });

  final String text;
  final bool article;
  final ValueChanged<String>? onSelection;

  static Uri? webLink(String? href) {
    if (href == null) return null;
    final uri = Uri.tryParse(href);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }

  Future<void> _open(BuildContext context, String? href) async {
    final uri = webLink(href);
    if (uri != null) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
      } on Exception {
        // A browser may be missing or unavailable.
      }
    }
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(context.tr('无法打开链接'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final body = TextStyle(
      color: colors.onSurface,
      fontSize: 15.5,
      height: article ? 1.8 : 1.62,
      letterSpacing: article ? 0 : -0.1,
    );
    TextStyle heading(double size) =>
        body.copyWith(fontSize: size, fontWeight: FontWeight.w600, height: 1.4);

    return SelectionArea(
      onSelectionChanged: onSelection == null
          ? null
          : (value) => onSelection!(value?.plainText ?? ''),
      child: MarkdownBody(
        data: text,
        softLineBreak: true,
        fitContent: !article,
        onTapLink: (_, href, _) => _open(context, href),
        // Never load remote or local images from a received message.
        imageBuilder: (uri, _, alt) => InkWell(
          onTap: () => _open(context, uri.toString()),
          child: Text(
            (alt?.isNotEmpty ?? false) ? alt! : uri.toString(),
            style: body.copyWith(color: colors.primary),
          ),
        ),
        styleSheet: MarkdownStyleSheet(
          p: body,
          a: TextStyle(
            color: colors.primary,
            decoration: TextDecoration.underline,
          ),
          h1: heading(article ? 23 : 20),
          h2: heading(article ? 20 : 18),
          h3: heading(17),
          h4: heading(16),
          h5: heading(15.5),
          h6: heading(15.5),
          listBullet: body,
          listIndent: 19,
          blockSpacing: article ? 12 : 7,
          blockquote: body.copyWith(color: colors.onSurfaceVariant),
          blockquoteDecoration: BoxDecoration(
            border: Border(left: BorderSide(color: colors.primary, width: 3)),
          ),
          code: body.copyWith(
            fontFamily: 'monospace',
            fontSize: 14,
            backgroundColor: colors.onSurface.withValues(alpha: 0.05),
          ),
          codeblockDecoration: BoxDecoration(
            color: colors.onSurface.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(9),
          ),
          tableBody: body.copyWith(fontSize: 14),
          tableHead: heading(14),
          tableColumnWidth: const IntrinsicColumnWidth(),
          tableCellsPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 6,
          ),
          tableHeadCellsDecoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
          ),
          tableBorder: TableBorder.all(color: colors.outlineVariant),
        ),
      ),
    );
  }
}
