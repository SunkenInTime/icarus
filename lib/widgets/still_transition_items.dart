import 'package:flutter/widgets.dart';
import 'package:icarus/const/coordinate_system.dart';
import 'package:icarus/const/transition_data.dart';

final _drawn = Expando<({Object look, Widget view})>();

Widget drawnOnceIfStill(
  PageTransitionEntry entry,
  Object sizesAndSide,
  Widget Function(PageTransitionEntry entry) draw,
) {
  if (entry.kind != TransitionKind.none) return draw(entry);
  final look = (sizesAndSide, CoordinateSystem.instance.effectiveSize);
  if (_drawn[entry] case final drawn? when drawn.look == look) {
    return drawn.view;
  }
  final view = draw(entry);
  _drawn[entry] = (look: look, view: view);
  return view;
}
