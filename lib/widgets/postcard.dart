import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_drawing/path_drawing.dart';

typedef _Json = Map<String, dynamic>;
typedef _Layer = ({String motif, int x, int y, double scale, int angle});
typedef _Shape = ({String color, Path path, double? width});
typedef _Topic = ({_Json data, RegExp? matches, Map<RegExp, String> subjects});

Color _color(String hex) =>
    Color(0xff000000 | int.parse(hex.substring(1), radix: 16));

RegExp _keywords(List<String> words) {
  final latin = RegExp(r'^[a-z]+$');
  return RegExp(
    words
        .map((s) => latin.hasMatch(s) ? '\\b$s\\b' : RegExp.escape(s))
        .join('|'),
  );
}

_Topic _topic(_Json data) {
  final words = (data['words'] as List).cast<String>();
  return (
    data: data,
    matches: words.isEmpty ? null : _keywords(words),
    subjects: {
      for (final s in (data['subjects'] as List).cast<_Json>())
        _keywords((s['words'] as List).cast<String>()): s['motif'] as String,
    },
  );
}

// Keep the catalog, UTF-16 seed and unsigned arithmetic in sync with desktop.
class PostcardArt {
  PostcardArt._(_Json data)
    : _topics = (data['topics'] as List).cast<_Json>().map(_topic).toList(),
      _layouts = (data['layouts'] as List).cast<_Json>(),
      _palettes = (data['palettes'] as _Json).map(
        (name, value) => MapEntry(
          name,
          (value as _Json).map(
            (key, hex) => MapEntry(key, _color(hex as String)),
          ),
        ),
      ),
      _drawings = (data['drawings'] as _Json).map(
        (name, paths) => MapEntry(
          name,
          (paths as List)
              .cast<_Json>()
              .map(
                (entry) => (
                  color: entry['color'] as String,
                  path: parseSvgPathData(entry['path'] as String),
                  width: (entry['width'] as num?)?.toDouble(),
                ),
              )
              .toList(),
        ),
      );

  // Parse each vector path once for the whole gallery.
  static final catalog = rootBundle
      .loadString('assets/postcards.json')
      .then((text) => PostcardArt._(jsonDecode(text) as _Json));
  final List<_Topic> _topics;
  final List<_Json> _layouts;
  final Map<String, Map<String, Color>> _palettes;
  final Map<String, List<_Shape>> _drawings;

  _Topic? _match(String lower) {
    for (final topic in _topics) {
      if (topic.matches?.hasMatch(lower) ?? false) return topic;
    }
    return null;
  }

  ({String topic, String palette, List<_Layer> layers}) compose(
    String id,
    String title,
    String summary,
  ) {
    final heading = title.toLowerCase();
    final description = summary.toLowerCase();
    final match = _match(heading) ?? _match(description) ?? _topics.last;
    final topic = match.data;
    String? subjectFor(String text) => match.subjects.entries
        .where((entry) => entry.key.hasMatch(text))
        .firstOrNull
        ?.value;
    final subject = subjectFor(heading) ?? subjectFor(description);
    final layers = <_Layer>[];
    var state = 2166136261;
    for (final code in id.codeUnits) {
      state = ((state ^ code) * 16777619) & 0xffffffff;
    }
    int next(int length) {
      state = (state * 1664525 + 1013904223) & 0xffffffff;
      return (state >> 8) % length;
    }

    T pick<T>(List<T> values) => values[next(values.length)];
    List<String> options(String key) => (topic[key] as List).cast<String>();
    void add(String motif, int x, int y, double scale, int angle) {
      layers.add((motif: motif, x: x, y: y, scale: scale, angle: angle));
    }

    final palette = pick(options('palettes'));
    final layout = pick(_layouts);
    add(
      pick(options('backgrounds')),
      190 + next(21),
      55 + next(11),
      1,
      next(9) - 4,
    );
    if (topic['id'] == 'walk' || topic['id'] == 'journey') {
      add('trail', 200, 60, 1, next(11) - 5);
    }
    for (var i = 0; i < 10; i++) {
      add(
        pick(options('marks')),
        6 + i * 41 + next(22),
        (i.isOdd ? 76 : 9) + next(37),
        (11 + next(11)) / 100,
        next(51) - 25,
      );
    }

    const slots = ['edge', 'small', 'left', 'right', 'hero'];
    final chosen = <String, String>{};
    for (final slot in slots.reversed) {
      final pool = slot == 'hero' && subject != null
          ? [subject]
          : options(slot);
      final available = pool
          .where((name) => !chosen.containsValue(name))
          .toList();
      if (available.isNotEmpty) chosen[slot] = pick(available);
    }
    for (final slot in slots) {
      final motif = chosen[slot];
      if (motif == null) continue;
      final values = layout[slot] as List;
      add(
        motif,
        (values[0] as int) + next(13) - 6,
        (values[1] as int) + next(7) - 3,
        (values[2] as num) * (94 + next(12)) / 100,
        (values[3] as int) + next(15) - 7,
      );
    }
    return (topic: topic['id'] as String, palette: palette, layers: layers);
  }
}

class Postcard extends StatelessWidget {
  const Postcard({
    super.key,
    required this.id,
    required this.title,
    required this.summary,
  });
  final String id, title, summary;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: 3.3,
      child: FutureBuilder(
        future: PostcardArt.catalog,
        builder: (_, snapshot) {
          final art = snapshot.data;
          if (art == null) {
            return ColoredBox(color: colors.surfaceContainerHigh);
          }
          return RepaintBoundary(
            child: CustomPaint(
              painter: _PostcardPainter(
                art,
                id,
                title,
                summary,
                colors.brightness == Brightness.dark,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PostcardPainter extends CustomPainter {
  _PostcardPainter(this.art, this.id, this.title, this.summary, this.dark);
  final PostcardArt art;
  final String id, title, summary;
  final bool dark;

  @override
  bool shouldRepaint(_PostcardPainter old) =>
      old.art != art ||
      old.id != id ||
      old.title != title ||
      old.summary != summary ||
      old.dark != dark;

  @override
  void paint(Canvas canvas, Size size) {
    final design = art.compose(id, title, summary);
    final colors = art._palettes[design.palette]!;
    final brush = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.drawRect(bounds, brush..color = colors['base']!);
    final scale = math.max(size.width / 400, size.height / 120);
    canvas.translate(
      (size.width - 400 * scale) / 2,
      (size.height - 120 * scale) / 2,
    );
    canvas.scale(scale);
    for (final layer in design.layers) {
      canvas.save();
      canvas.translate(layer.x.toDouble(), layer.y.toDouble());
      canvas.rotate(layer.angle * math.pi / 180);
      canvas.scale(layer.scale);
      for (final shape in art._drawings[layer.motif]!) {
        brush
          ..color = colors[shape.color] ?? _color(shape.color)
          ..style = shape.width == null
              ? PaintingStyle.fill
              : PaintingStyle.stroke
          ..strokeWidth = shape.width ?? 0;
        canvas.drawPath(shape.path, brush);
      }
      canvas.restore();
    }
    canvas.restore();
    if (dark) canvas.drawRect(bounds, Paint()..color = const Color(0x33000000));
  }
}
