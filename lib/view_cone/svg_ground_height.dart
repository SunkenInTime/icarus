import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Baked primary ground. Its triangles supply heights, never collision edges.
/// Separate raised surfaces remain explicit support choices in the map model.
class SvgGroundHeight {
  SvgGroundHeight.fromJson(Map<String, dynamic> json) {
    final rawVertices = json['vertices'];
    final rawTriangles = json['triangles'];
    if (rawVertices is! List ||
        rawVertices.length % 3 != 0 ||
        rawTriangles is! List ||
        rawTriangles.length % 3 != 0) {
      throw const FormatException('Invalid ground arrays.');
    }
    final triangleCount = rawTriangles.length ~/ 3;
    final standing = _standingTriangles(
      json['standingTriangles'],
      triangleCount,
    );
    if (rawVertices is Float64List) {
      if (rawVertices.any((value) => !value.isFinite)) {
        throw const FormatException('Invalid ground vertex.');
      }
      _vertices = rawVertices;
    } else {
      _vertices = Float64List(rawVertices.length);
      for (var i = 0; i < rawVertices.length; i++) {
        final value = rawVertices[i];
        if (value is! num || !value.isFinite) {
          throw const FormatException('Invalid ground vertex.');
        }
        _vertices[i] = value.toDouble();
      }
    }
    final vertexCount = _vertices.length ~/ 3;
    for (var i = 0; i < rawTriangles.length; i += 3) {
      final a = rawTriangles[i], b = rawTriangles[i + 1];
      final c = rawTriangles[i + 2];
      if (a is! int ||
          b is! int ||
          c is! int ||
          a < 0 ||
          b < 0 ||
          c < 0 ||
          a >= vertexCount ||
          b >= vertexCount ||
          c >= vertexCount) {
        throw const FormatException('Invalid ground triangle.');
      }
      final triangle = _GroundTriangle(
        _vertices,
        a,
        b,
        c,
        standing[_triangles.length],
      );
      if (triangle.determinant.abs() < 1e-12) {
        throw const FormatException('Degenerate ground triangle.');
      }
      _triangles.add(triangle);
    }
  }

  static List<bool> _standingTriangles(Object? raw, int triangleCount) {
    final standing = List.filled(triangleCount, false);
    if (raw == null) return standing;
    if (raw is! List ||
        raw.any((v) => v is! int || v < 0 || v >= triangleCount)) {
      throw const FormatException('Invalid physical ground triangle indices.');
    }
    for (final index in raw.cast<int>()) {
      if (standing[index]) {
        throw const FormatException(
            'Duplicate physical ground triangle index.');
      }
      standing[index] = true;
    }
    return standing;
  }

  late final Float64List _vertices;
  final _triangles = <_GroundTriangle>[];
  late final _grid = _CellGrid(_triangles);

  void prepareGrid() => _grid;

  /// Every reference vertex inside [bounds] with its height, in load order.
  Iterable<(Offset, double)> verticesIn(Rect bounds) sync* {
    for (var i = 0; i < _vertices.length; i += 3) {
      final x = _vertices[i], y = _vertices[i + 1];
      if (x >= bounds.left &&
          x < bounds.right &&
          y >= bounds.top &&
          y < bounds.bottom) {
        yield (Offset(x, y), _vertices[i + 2]);
      }
    }
  }

  double? heightAt(Offset point) {
    return _heightAt(point, requireStanding: false);
  }

  /// Only the first covering ground triangle can establish a physical floor.
  double? standingHeightAt(Offset point) =>
      _heightAt(point, requireStanding: true);

  double? _heightAt(Offset point, {required bool requireStanding}) {
    for (final triangle in _grid.cellAt(point)) {
      final value = triangle.heightAt(point);
      if (value != null)
        return !requireStanding || triangle.standingAllowed ? value : null;
    }
    return null;
  }
}

class _CellGrid {
  factory _CellGrid(List<_GroundTriangle> triangles) {
    if (triangles.isEmpty) return _CellGrid._(0, 0, 0, 0, Int32List(1), []);
    var left = triangles.first.left, top = triangles.first.top;
    var right = triangles.first.right, bottom = triangles.first.bottom;
    for (final triangle in triangles) {
      left = math.min(left, triangle.left);
      top = math.min(top, triangle.top);
      right = math.max(right, triangle.right);
      bottom = math.max(bottom, triangle.bottom);
    }
    final column0 = _cell(left), row0 = _cell(top);
    final columns = _cell(right) - column0 + 1;
    final rows = _cell(bottom) - row0 + 1;
    void forEachCell(_GroundTriangle triangle, void Function(int) visit) {
      for (var x = _cell(triangle.left); x <= _cell(triangle.right); x++) {
        for (var y = _cell(triangle.top); y <= _cell(triangle.bottom); y++) {
          visit((y - row0) * columns + x - column0);
        }
      }
    }

    final starts = Int32List(columns * rows + 1);
    for (final triangle in triangles) {
      forEachCell(triangle, (cell) => starts[cell + 1]++);
    }
    for (var cell = 0; cell < columns * rows; cell++) {
      starts[cell + 1] += starts[cell];
    }
    final filled = Int32List.fromList(starts);
    final entries = List.filled(starts.last, triangles.first);
    for (final triangle in triangles) {
      forEachCell(triangle, (cell) => entries[filled[cell]++] = triangle);
    }
    return _CellGrid._(column0, row0, columns, rows, starts, entries);
  }

  _CellGrid._(
    this.column0,
    this.row0,
    this.columns,
    this.rows,
    this._starts,
    this._entries,
  );

  static const size = 16;
  static int _cell(double coordinate) => (coordinate / size).floor();

  final int column0, row0, columns, rows;
  final Int32List _starts;
  final List<_GroundTriangle> _entries;

  Iterable<_GroundTriangle> cellAt(Offset point) {
    final column = _cell(point.dx) - column0, row = _cell(point.dy) - row0;
    if (column < 0 || column >= columns || row < 0 || row >= rows) {
      return const [];
    }
    final cell = row * columns + column;
    return _entries.getRange(_starts[cell], _starts[cell + 1]);
  }
}

class _GroundTriangle {
  factory _GroundTriangle(
    Float64List vertices,
    int a,
    int b,
    int c,
    bool standingAllowed,
  ) {
    final ax = vertices[a * 3], ay = vertices[a * 3 + 1];
    final bx = vertices[b * 3], by = vertices[b * 3 + 1];
    final cx = vertices[c * 3], cy = vertices[c * 3 + 1];
    final az = vertices[a * 3 + 2];
    final abx = bx - ax, aby = by - ay, acx = cx - ax, acy = cy - ay;
    return _GroundTriangle._(
      ax: ax,
      ay: ay,
      az: az,
      abx: abx,
      aby: aby,
      abz: vertices[b * 3 + 2] - az,
      acx: acx,
      acy: acy,
      acz: vertices[c * 3 + 2] - az,
      determinant: abx * acy - aby * acx,
      standingAllowed: standingAllowed,
      left: math.min(ax, math.min(bx, cx)),
      right: math.max(ax, math.max(bx, cx)),
      top: math.min(ay, math.min(by, cy)),
      bottom: math.max(ay, math.max(by, cy)),
    );
  }

  _GroundTriangle._({
    required this.ax,
    required this.ay,
    required this.az,
    required this.abx,
    required this.aby,
    required this.abz,
    required this.acx,
    required this.acy,
    required this.acz,
    required this.determinant,
    required this.standingAllowed,
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
  });

  final double ax, ay, az, abx, aby, abz, acx, acy, acz, determinant;
  final double left, right, top, bottom;
  final bool standingAllowed;

  double? heightAt(Offset point) {
    final dx = point.dx - ax, dy = point.dy - ay;
    final u = (dx * acy - dy * acx) / determinant;
    final v = (abx * dy - aby * dx) / determinant;
    if (u < -1e-9 || v < -1e-9 || u + v > 1 + 1e-9) return null;
    return az + u * abz + v * acz;
  }
}
