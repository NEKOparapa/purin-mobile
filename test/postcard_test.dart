import 'package:flutter_test/flutter_test.dart';
import 'package:purin_mobile/widgets/postcard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('手机和桌面使用相同的构图，标题优先于摘要', () async {
    final art = await PostcardArt.catalog;
    final card = art.compose('0', '沿着湖边，慢慢走一圈', '附近有一家咖啡店');
    expect(card.topic, 'walk');
    expect(card.palette, 'pool');
    expect(card.layers.first.motif, 'route');
    expect(card.layers.last, (
      motif: 'sail',
      x: 201,
      y: 57,
      scale: 1.0176,
      angle: -3,
    ));
    expect(art.compose('mat_a5c', '记下来', '关于咖啡的笔记').layers.last.motif, 'cup');
    expect(art.compose('a', 'Forest hours', '').topic, 'everyday');
    expect(art.compose('a', 'Rainy BIKE ride', '').layers.last.motif, 'bike');
  });

  test('同一主题按内容选择主图，同一份资料重新打开不变', () async {
    final art = await PostcardArt.catalog;
    expect(art.compose('a', '雨后的公园', '').layers.last.motif, 'umbrella');
    expect(art.compose('a', '周末轻徒步', '').layers.last.motif, 'pack');
    final card = art.compose('a', '散步', '');
    expect(art.compose('b', '散步', '').layers, isNot(equals(card.layers)));
    expect(art.compose('a', '散步', '').layers, equals(card.layers));
  });
}
