import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

class StillWhileCovered extends StatefulWidget {
  const StillWhileCovered({super.key, required this.child});

  final Widget child;

  @override
  State<StillWhileCovered> createState() => _StillWhileCoveredState();
}

class _StillWhileCoveredState extends State<StillWhileCovered> {
  late Widget _shown = widget.child;
  ValueListenable<TickerModeData>? _tickers;

  void _coverChanged() {
    if (_tickers!.value.enabled && !identical(_shown, widget.child)) {
      setState(() {});
    }
  }

  void _followCover() {
    final tickers = TickerMode.getValuesNotifier(context);
    if (identical(tickers, _tickers)) return;
    _tickers?.removeListener(_coverChanged);
    _tickers = tickers..addListener(_coverChanged);
  }

  @override
  void initState() {
    super.initState();
    _followCover();
  }

  @override
  void activate() {
    super.activate();
    _followCover();
  }

  @override
  void dispose() {
    _tickers?.removeListener(_coverChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_tickers!.value.enabled) _shown = widget.child;
    return _shown;
  }
}
