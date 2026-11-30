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
