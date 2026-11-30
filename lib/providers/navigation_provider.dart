import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Active bottom navigation bar tab index (0..4).
class NavigationTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void selectTab(int index) {
    state = index.clamp(0, 4);
  }
}

final navigationTabProvider = NotifierProvider<NavigationTabNotifier, int>(
  NavigationTabNotifier.new,
);
