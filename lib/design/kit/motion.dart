import 'package:flutter/material.dart';

/// Shared motion language of the app.
///
/// Short, coordinated transitions keep actions feeling like one continuous
/// workspace. The durations stay below the point where an
/// interaction starts to feel blocked, while preserving enough movement to
/// communicate hierarchy.
abstract final class AppMotion {
  static const Duration instant = Duration(milliseconds: 90);
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration standard = Duration(milliseconds: 190);
  static const Duration routeForward = Duration(milliseconds: 280);
  static const Duration routeReverse = Duration(milliseconds: 230);
  static const Duration detailForward = Duration(milliseconds: 340);
  static const Duration detailReverse = Duration(milliseconds: 280);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;

  static const AnimationStyle sheet = AnimationStyle(
    duration: standard,
    reverseDuration: fast,
    curve: enter,
    reverseCurve: exit,
  );

  static const AnimationStyle dialog = AnimationStyle(
    duration: standard,
    reverseDuration: fast,
    curve: enter,
    reverseCurve: exit,
  );
}

/// Cupertino's transition supplies the spatial continuity users expect:
/// the entering page slides over the current one while the previous page moves
/// with subtle parallax. Flutter's stock duration is 500 ms; this keeps the
/// same motion model with snappier timings.
class AppPageTransitionsBuilder extends CupertinoPageTransitionsBuilder {
  const AppPageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.routeForward;

  @override
  Duration get reverseTransitionDuration => AppMotion.routeReverse;
}
