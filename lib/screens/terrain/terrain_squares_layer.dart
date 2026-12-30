import 'dart:math' as math;

import 'package:flutter_map/flutter_map.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Which ground a square has on this phone, if any.
enum SquareGround {
  none,
  fromService,
  fromServer,

  /// From an installation that has other ground by now.
  outOfDate,
}

/// What one square of the map shows. Squares nothing is known of have none.
@immutable
class TerrainSquare {
  const TerrainSquare({
    this.ground = SquareGround.none,
    this.selected = false,
    this.progress,
  });

  final SquareGround ground;
  final bool selected;

  /// From 0 to 1 while the area waits or is being downloaded, else null.
  final double? progress;

  @override
  bool operator ==(Object other) =>
      other is TerrainSquare &&
      other.ground == ground &&
      other.selected == selected &&
      other.progress == progress;

  @override
  int get hashCode => Object.hash(ground, selected, progress);
}

/// The fixed squares ground is downloaded in, drawn over a map that is not
/// rotated.
///
/// The grid is drawn as lines across the map, not square by square, so its
/// cost does not grow with the number of squares; and only from
/// [gridZoom], where a square can be told from its neighbours. Marked
/// squares are drawn at every zoom.
class TerrainSquaresLayer extends StatelessWidget {
  const TerrainSquaresLayer({
    required this.squares,
    this.finer = const {},
    super.key,
  });

  final Map<GroundTileId, TerrainSquare> squares;

  /// Where finer ground was asked for, and whether there was any.
  final Map<FineGroundPart, bool> finer;

  /// Here a square is 32 pixels wide.
  static const double gridZoom = 7;

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: TerrainSquaresPainter(
          origin: camera.pixelOrigin,
          zoom: camera.zoom,
          squares: squares,
          finer: finer,
        ),
      ),
    );
  }
}

class TerrainSquaresPainter extends CustomPainter {
  TerrainSquaresPainter({
    required this.origin,
    required this.zoom,
    required this.squares,
    this.finer = const {},
  }) : _world = 256 * math.pow(2, zoom).toDouble();

  /// The map's top left corner, in pixels of the whole world.
  final Offset origin;
  final double zoom;
  final Map<GroundTileId, TerrainSquare> squares;
  final Map<FineGroundPart, bool> finer;

  final double _world;

  double get _squareWidth => _world / TerrainGrid.columns;

  // The map pictures are light or a photograph in either theme, so these
  // stand out by themselves rather than follow the theme.
  static const Color _line = Color(0x99000000);
  static const Color _lineHalo = Color(0x99FFFFFF);
  static const Color _onPhone = Color(0xFF1B7F3B);
  static const Color _outOfDate = Color(0xFF6B4E00);
  static const Color _coming = Color(0xFF0B57A4);
  static const Color _selected = Color(0xFFC2410C);
  static const Color _finer = Color(0xFF0B4F24);
  static const Color _noFiner = Color(0xFF5F6368);

  double _x(num column) => column / TerrainGrid.columns * _world - origin.dx;

  double _y(num row) {
    final latitude = (row * TerrainGrid.cellDegrees - 90).clamp(
      -TerrainGrid.maxLatitude,
      TerrainGrid.maxLatitude,
    );
    final s = math.sin(latitude * math.pi / 180);
    return (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * _world -
        origin.dy;
  }

  int _rowAt(double y) {
    final up = math.pi * (1 - 2 * (y + origin.dy) / _world);
    final latitude =
        (2 * math.atan(math.exp(up)) - math.pi / 2) * 180 / math.pi;
    return ((latitude + 90) / TerrainGrid.cellDegrees).floor();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    if (zoom >= TerrainSquaresLayer.gridZoom) _paintGrid(canvas, size);
    for (final MapEntry(key: cell, value: square) in squares.entries) {
      // The map repeats the world side by side.
      for (final turn in const [-1, 0, 1]) {
        final column = cell.x + turn * TerrainGrid.columns;
        final rect = Rect.fromLTRB(
          _x(column),
          _y(cell.y + 1),
          _x(column + 1),
          _y(cell.y),
        );
        if (rect.overlaps(Offset.zero & size))
          _paintSquare(canvas, rect, square);
      }
    }
    finer.forEach((part, found) => _paintPart(canvas, size, part, found));
  }

  void _paintPart(Canvas canvas, Size size, FineGroundPart part, bool found) {
    final units = FineGroundPart.unitsAcross(part.cell);
    for (final turn in const [-1, 0, 1]) {
      final around = turn * TerrainGrid.columns;
      final rect = Rect.fromLTRB(
        _x(part.startX / units + around),
        _y((part.endY + 1) / units),
        _x((part.endX + 1) / units + around),
        _y(part.startY / units),
      );
      if (!rect.overlaps(Offset.zero & size)) continue;
      final color = found ? _finer : _noFiner;
      canvas
        ..drawRect(rect, Paint()..color = color.withValues(alpha: 0.35))
        ..drawRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = color,
        );
      if (rect.width < 28 || rect.height < 24) continue;
      final icon = found ? Icons.zoom_in : Icons.block;
      _paintSign(canvas, rect, _glyph(icon), color, icon);
    }
  }

  void _paintGrid(Canvas canvas, Size size) {
    final lines = Path();
    final top = math.max(0.0, _y(TerrainGrid.rows));
    final bottom = math.min(size.height, _y(0));
    final first = (origin.dx / _squareWidth).floor();
    final last = ((origin.dx + size.width) / _squareWidth).ceil();
    for (var column = first; column <= last; column++) {
      lines
        ..moveTo(_x(column), top)
        ..lineTo(_x(column), bottom);
    }
    for (var row = _rowAt(bottom); row <= _rowAt(top) + 1; row++) {
      lines
        ..moveTo(0, _y(row))
        ..lineTo(size.width, _y(row));
    }
    final paint = Paint()..style = PaintingStyle.stroke;
    canvas
      ..drawPath(
        lines,
        paint
          ..color = _lineHalo
          ..strokeWidth = 3,
      )
      ..drawPath(
        lines,
        paint
          ..color = _line
          ..strokeWidth = 1,
      );
  }

  void _paintSquare(Canvas canvas, Rect rect, TerrainSquare square) {
    final progress = square.progress;
    final base = progress != null
        ? _coming
        : switch (square.ground) {
            SquareGround.none => null,
            SquareGround.outOfDate => _outOfDate,
            _ => _onPhone,
          };
    if (base != null) {
      canvas
        ..drawRect(rect, Paint()..color = base.withValues(alpha: 0.3))
        ..drawRect(
          rect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = base,
        );
    }
    if (square.selected) {
      canvas
        ..drawRect(rect, Paint()..color = _selected.withValues(alpha: 0.3))
        ..drawRect(
          rect.deflate(1.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = _selected,
        );
    }
    // Told by a sign as well as by the colour.
    if (rect.width < 28) return;
    if (progress != null) {
      _paintSign(canvas, rect, '${(progress * 100).floor()}%', _coming);
    } else if (base != null) {
      final icon = switch (square.ground) {
        SquareGround.outOfDate => Icons.update,
        SquareGround.fromServer => Icons.dns,
        _ => Icons.check,
      };
      _paintSign(canvas, rect, _glyph(icon), base, icon);
    } else if (square.selected) {
      _paintSign(canvas, rect, _glyph(Icons.add), _selected, Icons.add);
    }
  }

  static String _glyph(IconData icon) => String.fromCharCode(icon.codePoint);

  static void _paintSign(
    Canvas canvas,
    Rect rect,
    String text,
    Color color, [
    IconData? icon,
  ]) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: icon == null ? 12 : 20,
          fontWeight: FontWeight.bold,
          fontFamily: icon?.fontFamily,
          package: icon?.fontPackage,
          backgroundColor: icon == null ? const Color(0xCCFFFFFF) : null,
          shadows: const [Shadow(color: Color(0xFFFFFFFF), blurRadius: 3)],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter
      ..paint(
        canvas,
        rect.center - Offset(painter.width / 2, painter.height / 2),
      )
      ..dispose();
  }

  @override
  bool shouldRepaint(TerrainSquaresPainter old) =>
      old.origin != origin ||
      old.zoom != zoom ||
      !identical(old.squares, squares) ||
      !identical(old.finer, finer);
}
