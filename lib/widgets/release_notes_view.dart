import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'design_system.dart';

/// Renders a GitHub release body as Markdown.
///
/// The body is remote text, so images are shown as their alt text instead of
/// being fetched, and links are rendered as styled text: opening a URL would
/// need a platform launcher this app does not ship.
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView(this.markdown, {super.key});

  final String markdown;

  @override
  Widget build(BuildContext context) {
    final colors = LensColors.of(context);
    final body = TextStyle(
      fontSize: 12,
      height: 1.75,
      color: colors.text,
      fontFamily: 'NotoSansSC',
    );
    TextStyle heading(double size) => body.copyWith(
      fontSize: size,
      height: 1.5,
      fontWeight: FontWeight.w700,
      color: colors.ink,
    );
    return MarkdownBody(
      data: markdown,
      selectable: true,
      // GitHub bodies put one sentence per source line; keeping the soft break
      // would insert a gap wherever the author wrapped their text.
      softLineBreak: false,
      imageBuilder: (uri, title, alt) => Text(
        alt?.trim().isNotEmpty == true ? '[图片：${alt!.trim()}]' : '[图片]',
        style: body.copyWith(color: colors.muted, fontStyle: FontStyle.italic),
      ),
      // The bundled CJK faces have no bullet glyph, so list markers are drawn
      // here instead of taken from the font.
      bulletBuilder: (parameters) => switch (parameters.style) {
        BulletStyle.orderedList => Text(
          '${parameters.index + 1}.',
          textAlign: TextAlign.right,
          style: body,
        ),
        BulletStyle.unorderedList => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              color: colors.muted,
              shape: BoxShape.circle,
            ),
          ),
        ),
      },
      styleSheet: MarkdownStyleSheet(
        p: body,
        pPadding: const EdgeInsets.only(bottom: 6),
        a: body.copyWith(
          color: colors.primary,
          decoration: TextDecoration.underline,
          decorationColor: colors.primary,
        ),
        em: body.copyWith(fontStyle: FontStyle.italic),
        strong: body.copyWith(fontWeight: FontWeight.w700, color: colors.ink),
        del: body.copyWith(decoration: TextDecoration.lineThrough),
        h1: heading(15),
        h1Padding: const EdgeInsets.only(top: 4, bottom: 6),
        h2: heading(13.5),
        h2Padding: const EdgeInsets.only(top: 4, bottom: 6),
        h3: heading(12.5),
        h3Padding: const EdgeInsets.only(top: 2, bottom: 4),
        h4: heading(12),
        h4Padding: const EdgeInsets.only(top: 2, bottom: 4),
        h5: heading(12),
        h5Padding: const EdgeInsets.only(top: 2, bottom: 4),
        h6: heading(12),
        h6Padding: const EdgeInsets.only(top: 2, bottom: 4),
        // Keep the CJK family for inline code: a monospace family that only
        // covers Latin leaves Chinese code spans as boxes.
        code: body.copyWith(
          fontSize: 11.5,
          backgroundColor: colors.surfaceVariant,
          color: colors.ink,
        ),
        codeblockPadding: const EdgeInsets.all(10),
        codeblockDecoration: BoxDecoration(
          color: colors.surfaceVariant,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: colors.border),
        ),
        blockquote: body.copyWith(color: colors.muted),
        blockquotePadding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        blockquoteDecoration: BoxDecoration(
          color: colors.surfaceVariant,
          border: Border(left: BorderSide(color: colors.primary, width: 3)),
        ),
        listBullet: body,
        listBulletPadding: const EdgeInsets.only(right: 6),
        blockSpacing: 8,
        listIndent: 20,
        tableHead: body.copyWith(
          fontWeight: FontWeight.w700,
          color: colors.ink,
        ),
        tableBody: body,
        tableCellsPadding: const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 5,
        ),
        tableBorder: TableBorder.all(color: colors.border, width: 1),
        tablePadding: const EdgeInsets.only(bottom: 6),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: colors.border)),
        ),
      ),
    );
  }
}
