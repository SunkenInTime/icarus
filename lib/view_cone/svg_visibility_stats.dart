class SvgVisibilityStats {
  const SvgVisibilityStats(this.rayCount, this.edgeTests, this.spatialNodes,
      this.unknownWallHits, this.elapsedMicroseconds,
      {this.preparationMicros = 0,
      this.candidateMicros = 0,
      this.nativeMicros = 0});
  final double nativeMicros;
  final int preparationMicros, candidateMicros;
  final int rayCount,
      edgeTests,
      spatialNodes,
      unknownWallHits,
      elapsedMicroseconds;
}
