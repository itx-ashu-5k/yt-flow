import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Active bottom navigation bar tab index (0..3: Home, Downloads, History, Settings).
class NavigationTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void selectTab(int index) {
    state = index.clamp(0, 3);
  }
}

final navigationTabProvider = NotifierProvider<NavigationTabNotifier, int>(
  NavigationTabNotifier.new,
);

/// Counter incremented when user double-taps Home tab or taps the YT Flow logo
/// to reset Home search/analysis and scroll smoothly back to top.
class HomeResetTickNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void trigger() {
    state = state + 1;
  }
}

final homeResetTickProvider = NotifierProvider<HomeResetTickNotifier, int>(
  HomeResetTickNotifier.new,
);
