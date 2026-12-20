import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purin_mobile/widgets/markdown_content.dart';

void main() {
  test('allows external web links only', () {
    for (final value in [
      null,
      'file:///test',
      'data:text/html,hello',
      'javascript:alert(1)',
      '//example.org',
      'https://user@example.org',
      'https://',
    ]) {
      expect(MarkdownContent.webLink(value), isNull);
    }
    expect(
      MarkdownContent.webLink('https://example.org/path')?.host,
      'example.org',
    );
  });

  for (final article in [false, true]) {
    testWidgets(
      'GFM wraps in a narrow ${article ? "article" : "chat bubble"}',
      (tester) async {
        const text = '''
# 标题

**结论**
下一行

1. 先尝试
2. 再验证

> 引用

| 名称 | 值 |
| --- | --- |
| 频率 | 100 Hz |

```js
const text = "a long line of code that should scroll horizontally";
```

[来源](https://example.org/doc)

![插图](https://example.org/photo.png)
''';
        await tester.pumpWidget(
          MaterialApp(
            theme: article ? ThemeData.dark() : ThemeData.light(),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 210,
                  child: SingleChildScrollView(
                    child: MarkdownContent(text, article: article),
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('标题', findRichText: true), findsOneWidget);
        expect(find.text('结论\n下一行', findRichText: true), findsOneWidget);
        expect(find.text('来源', findRichText: true), findsOneWidget);
        expect(find.byType(Table), findsOneWidget);
        expect(find.byType(Image), findsNothing);
        expect(find.text('插图'), findsOneWidget);
        expect(find.byType(SelectionArea), findsOneWidget);
      },
    );
  }
}
