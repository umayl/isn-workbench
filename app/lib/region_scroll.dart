import 'dart:async';

import 'package:flutter/material.dart';

/// A bounded workbench region, not a scroller for the application shell.
class RegionScroll extends StatefulWidget {
  const RegionScroll({super.key, required this.child});

  final Widget child;

  @override
  State<RegionScroll> createState() => _RegionScrollState();
}

class _RegionScrollState extends State<RegionScroll> {
  final _controller = _RegionScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: Scrollbar(
      controller: _controller,
      child: SingleChildScrollView(
        controller: _controller,
        primary: false,
        child: widget.child,
      ),
    ),
  );
}

class _RegionScrollController extends ScrollController {
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _RegionScrollPosition(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
  );
}

class _RegionScrollPosition extends ScrollPositionWithSingleContext {
  _RegionScrollPosition({
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  double? _wheelTarget;
  int _wheelSequence = 0;

  bool get _reduceMotion =>
      MediaQuery.disableAnimationsOf(context.storageContext);

  @override
  void pointerScroll(double delta) {
    final sequence = ++_wheelSequence;
    if (_reduceMotion || delta == 0 || !hasContentDimensions) {
      _wheelTarget = null;
      super.pointerScroll(delta);
      return;
    }
    // Accumulate wheel deltas even when the preceding movement is still in flight.
    final target = _wheelTarget = ((_wheelTarget ?? pixels) + delta).clamp(
      minScrollExtent,
      maxScrollExtent,
    );
    unawaited(
      animateTo(
        target,
        duration: const Duration(milliseconds: 100),
        curve: Curves.easeOut,
      ).whenComplete(() {
        if (sequence == _wheelSequence) _wheelTarget = null;
      }),
    );
  }

  @override
  void goBallistic(double velocity) =>
      super.goBallistic(velocity != 0 && _reduceMotion ? 0 : velocity);
}
