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
    final standing = Uint8List(triangleCount);
    final rawStanding = json['standingTriangles'];
    if (rawStanding != null) {
      if (rawStanding is! List) {
        throw const FormatException('Invalid physical ground triangle indices.');
      }
      for (var i = 0; i < rawStanding.length; i++) {
        final v = rawStanding[i];
        if (v is! int || v < 0 || v >= triangleCount) {
          throw const FormatException(
              'Invalid physical ground triangle indices.');
        }
        if (standing[v] != 0) {
          throw const FormatException(
              'Duplicate physical ground triangle index.');
        }
        standing[v] = 1;
      }
    }
    _standing = standing;

    final vertexCount = rawVertices.length ~/ 3;
    final vx = Float64List(vertexCount);
    final vy = Float64List(vertexCount);
    final vz = Float64List(vertexCount);
    for (var i = 0, vi = 0; i < rawVertices.length; i += 3, vi++) {
      final rx = rawVertices[i];
      final ry = rawVertices[i + 1];
      final rz = rawVertices[i + 2];
      if (rx is! num ||
          !rx.isFinite ||
          ry is! num ||
          !ry.isFinite ||
          rz is! num ||
          !rz.isFinite) {
        throw const FormatException('Invalid ground vertex.');
      }
      vx[vi] = rx.toDouble();
      vy[vi] = ry.toDouble();
      vz[vi] = rz.toDouble();
    }
    _vx = vx;
    _vy = vy;
    _vz = vz;

    if (triangleCount == 0) {
      _invCellSize = 1.0 / 16.0;
      _minCellX = 0;
      _minCellY = 0;
      _gridWidth = 0;
      _gridHeight = 0;
      _triData = Float64List(0);
      _cellOffsets = Int32List(1);
      _cellTris = Int32List(0);
      return;
    }

    // Large baked meshes (100k+ triangles on Ascent/Bind/Icebox) pack hundreds
    // of triangles into a 16-unit cell; using 4-unit cells keeps buckets small
    // while keeping the grid under ~60 KB.
    final invCellSize = triangleCount > 15000 ? 0.25 : 0.0625;
    _invCellSize = invCellSize;

    final triData = Float64List(triangleCount * _triStride);
    final triMinCx = Int32List(triangleCount);
    final triMaxCx = Int32List(triangleCount);
    final triMinCy = Int32List(triangleCount);
    final triMaxCy = Int32List(triangleCount);
    var minCx = 0x7fffffff;
    var maxCx = -0x7fffffff;
    var minCy = 0x7fffffff;
    var maxCy = -0x7fffffff;

    for (var i = 0, ti = 0, base = 0;
        i < rawTriangles.length;
        i += 3, ti++, base += _triStride) {
      final ia = rawTriangles[i];
      final ib = rawTriangles[i + 1];
      final ic = rawTriangles[i + 2];
      if (ia is! int ||
          ia < 0 ||
          ia >= vertexCount ||
          ib is! int ||
          ib < 0 ||
          ib >= vertexCount ||
          ic is! int ||
          ic < 0 ||
          ic >= vertexCount) {
        throw const FormatException('Invalid ground triangle.');
      }
      final ax = vx[ia], ay = vy[ia], az = vz[ia];
      final bx = vx[ib], by = vy[ib], bz = vz[ib];
      final cx = vx[ic], cy = vy[ic], cz = vz[ic];
      final abx = bx - ax, aby = by - ay;
      final acx = cx - ax, acy = cy - ay;
      final det = abx * acy - aby * acx;
      if (det.abs() < 1e-12) {
        throw const FormatException('Degenerate ground triangle.');
      }
      triData[base] = ax;
      triData[base + 1] = ay;
      triData[base + 2] = az;
      triData[base + 3] = abx;
      triData[base + 4] = aby;
      triData[base + 5] = acx;
      triData[base + 6] = acy;
      triData[base + 7] = bz - az;
      triData[base + 8] = cz - az;
      triData[base + 9] = 1.0 / det;

      final left = math.min(ax, math.min(bx, cx));
      final right = math.max(ax, math.max(bx, cx));
      final top = math.min(ay, math.min(by, cy));
      final bottom = math.max(ay, math.max(by, cy));
      final cMinX = (left * invCellSize).floor();
      final cMaxX = (right * invCellSize).floor();
      final cMinY = (top * invCellSize).floor();
      final cMaxY = (bottom * invCellSize).floor();
      triMinCx[ti] = cMinX;
      triMaxCx[ti] = cMaxX;
      triMinCy[ti] = cMinY;
      triMaxCy[ti] = cMaxY;
      if (cMinX < minCx) minCx = cMinX;
      if (cMaxX > maxCx) maxCx = cMaxX;
      if (cMinY < minCy) minCy = cMinY;
      if (cMaxY > maxCy) maxCy = cMaxY;
    }
    _triData = triData;

    final gridWidth = maxCx - minCx + 1;
    final gridHeight = maxCy - minCy + 1;
    _minCellX = minCx;
    _minCellY = minCy;
    _gridWidth = gridWidth;
    _gridHeight = gridHeight;

    final cellCount = gridWidth * gridHeight;
    final counts = Int32List(cellCount);
    var totalRefs = 0;
    for (var ti = 0; ti < triangleCount; ti++) {
      final cMinX = triMinCx[ti];
      final cMaxX = triMaxCx[ti];
      final cMinY = triMinCy[ti];
      final cMaxY = triMaxCy[ti];
      for (var cy = cMinY; cy <= cMaxY; cy++) {
        final rowOffset = (cy - minCy) * gridWidth - minCx;
        for (var cx = cMinX; cx <= cMaxX; cx++) {
          counts[rowOffset + cx]++;
          totalRefs++;
        }
      }
    }

    final offsets = Int32List(cellCount + 1);
    var running = 0;
    for (var c = 0; c < cellCount; c++) {
      offsets[c] = running;
      running += counts[c];
      counts[c] = offsets[c];
    }
    offsets[cellCount] = running;

    final cellTris = Int32List(totalRefs);
    for (var ti = 0; ti < triangleCount; ti++) {
      final cMinX = triMinCx[ti];
      final cMaxX = triMaxCx[ti];
      final cMinY = triMinCy[ti];
      final cMaxY = triMaxCy[ti];
      for (var cy = cMinY; cy <= cMaxY; cy++) {
        final rowOffset = (cy - minCy) * gridWidth - minCx;
        for (var cx = cMinX; cx <= cMaxX; cx++) {
          final slot = rowOffset + cx;
          cellTris[counts[slot]++] = ti;
        }
      }
    }
    _cellOffsets = offsets;
    _cellTris = cellTris;
  }

  static const int _triStride = 10;

  late final Float64List _vx;
  late final Float64List _vy;
  late final Float64List _vz;
  late final Float64List _triData;
  late final Uint8List _standing;
  late final double _invCellSize;
  late final int _minCellX;
  late final int _minCellY;
  late final int _gridWidth;
  late final int _gridHeight;
  late final Int32List _cellOffsets;
  late final Int32List _cellTris;

  List<(Offset, double)>? _verticesCache;

  /// Every reference vertex with its height, in load order.
  /// Materialized lazily so parsing large meshes avoids allocating hundreds of
  /// thousands of boxed `(Offset, double)` records until actually read.
  List<(Offset, double)> get vertices => _verticesCache ??= List.unmodifiable([
        for (var i = 0; i < _vx.length; i++) (Offset(_vx[i], _vy[i]), _vz[i]),
      ]);

  /// Tests vertices whose `(x, y)` lies inside [bounds] without materializing
  /// [vertices] or boxing out-of-bounds points.
  bool anyVertexInBounds(
    Rect bounds,
    bool Function(Offset position, double height) predicate,
  ) {
    final left = bounds.left;
    final right = bounds.right;
    final top = bounds.top;
    final bottom = bounds.bottom;
    final vx = _vx;
    final vy = _vy;
    final vz = _vz;
    for (var i = 0; i < vx.length; i++) {
      final x = vx[i];
      if (x < left || x >= right) continue;
      final y = vy[i];
      if (y < top || y >= bottom) continue;
      if (predicate(Offset(x, y), vz[i])) return true;
    }
    return false;
  }

  double? heightAt(Offset point) {
    return _heightAt(point.dx, point.dy, requireStanding: false);
  }

  /// Only the first covering ground triangle can establish a physical floor.
  double? standingHeightAt(Offset point) =>
      _heightAt(point.dx, point.dy, requireStanding: true);

  double? _heightAt(double px, double py, {required bool requireStanding}) {
    final cx = (px * _invCellSize).floor() - _minCellX;
    if (cx < 0 || cx >= _gridWidth) return null;
    final cy = (py * _invCellSize).floor() - _minCellY;
    if (cy < 0 || cy >= _gridHeight) return null;
    final cellIndex = cy * _gridWidth + cx;
    final start = _cellOffsets[cellIndex];
    final end = _cellOffsets[cellIndex + 1];
    if (start == end) return null;
    final cellTris = _cellTris;
    final triData = _triData;
    final standing = _standing;
    for (var i = start; i < end; i++) {
      final ti = cellTris[i];
      final base = ti * _triStride;
      final dx = px - triData[base];
      final dy = py - triData[base + 1];
      final invDet = triData[base + 9];
      final u = (dx * triData[base + 6] - dy * triData[base + 5]) * invDet;
      if (u < -1e-9) continue;
      final v = (triData[base + 3] * dy - triData[base + 4] * dx) * invDet;
      if (v < -1e-9 || u + v > 1 + 1e-9) continue;
      if (requireStanding && standing[ti] == 0) return null;
      return triData[base + 2] + u * triData[base + 7] + v * triData[base + 8];
    }
    return null;
  }
}
