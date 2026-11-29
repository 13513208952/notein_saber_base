import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/tools/eraser.dart';
import 'package:sbn/has_size.dart';

final _options = StrokeOptions(
  size: 1, // small size so we have more precision in test
);
const _eraserPos = Offset(50, 50);

void main() {
  test('Test that the eraser tool erases the correct strokes', () {
    final eraser = Eraser(size: 10, mode: .object);

    final List<Stroke> strokesToErase = [
      // center
      _strokeWithPoint(_eraserPos),

      // 1 size downwards from center
      _strokeWithPoint(_eraserPos + const Offset(0, 1) * eraser.size),

      // 1 size right from center
      _strokeWithPoint(_eraserPos + const Offset(1, 0) * eraser.size),

      // 1 size diagonally from center
      _strokeWithPoint(_eraserPos + const Offset(1, 1) * sqrt(eraser.size)),

      // 0.5 sizes right from center
      _strokeWithPoint(_eraserPos + const Offset(0.5, 0) * eraser.size),

      // straight line that passes through center
      _strokeWithPoint(_eraserPos + const Offset(-20, -20) * eraser.size)
        ..addPoint(_eraserPos + const Offset(20, 20) * eraser.size)
        ..addPoint(_eraserPos + const Offset(20, 20) * eraser.size),
    ];

    final List<Stroke> strokesToKeep = [
      // > 1 size downwards from center
      _strokeWithPoint(_eraserPos + const Offset(0, 1.1) * eraser.size),

      // > 1 size right from center
      _strokeWithPoint(_eraserPos + const Offset(1.1, 0) * eraser.size),

      // > 1 size diagonally from center
      _strokeWithPoint(_eraserPos + const Offset(1, 1) * eraser.size),

      // 2 sizes right from center
      _strokeWithPoint(_eraserPos + const Offset(2, 0) * eraser.size),
    ];

    final strokes = <Stroke>[...strokesToErase, ...strokesToKeep];
    eraser.start(_eraserPos, 0, strokes);
    final erased = eraser.finish(strokes).map((edit) => edit.original).toList();

    for (final stroke in strokesToErase) {
      expect(
        erased,
        contains(stroke),
        reason: 'Stroke should be erased: $stroke',
      );
    }

    for (final stroke in strokesToKeep) {
      expect(
        erased,
        isNot(contains(stroke)),
        reason: 'Stroke should not be erased: $stroke',
      );
    }

  });

  test('swept trajectory preserves both ends of a sparse stroke', () {
    final original = _strokeWithPoint(const Offset(4, 50))
      ..addPoint(const Offset(96, 50));
    final strokes = [original];
    final eraser = Eraser(size: 5);
    eraser.start(const Offset(50, 30), 0, strokes);
    eraser.update(const Offset(50, 70), strokes);
    final edit = eraser.finish(strokes).single;
    expect(edit.original, same(original));
    expect(strokes, hasLength(2));
    expect(strokes.first.lowQualityPath.getBounds().right, lessThan(49));
    expect(strokes.last.lowQualityPath.getBounds().left, greaterThan(51));
  });

  test('lasso removes enclosed strokes, never along the open trajectory', () {
    final inside = _strokeWithPoint(const Offset(30, 30));
    final outside = _strokeWithPoint(const Offset(60, 60));
    final strokes = [inside, outside];
    final eraser = Eraser(mode: .lasso);
    eraser.start(const Offset(20, 20), 0, strokes);
    eraser.update(const Offset(40, 20), strokes);
    eraser.update(const Offset(40, 40), strokes);
    eraser.update(const Offset(20, 40), strokes);
    expect(strokes, [inside, outside]);
    expect(eraser.finish(strokes).single.original, same(inside));
    expect(strokes, [outside]);
  });
}

Stroke _strokeWithPoint(Offset point) => Stroke(
  color: Stroke.defaultColor,
  pressureEnabled: Stroke.defaultPressureEnabled,
  options: _options,
  pageIndex: 0,
  page: const HasSize(Size(100, 100)),
  toolId: .fountainPen,
)..addPoint(point);
