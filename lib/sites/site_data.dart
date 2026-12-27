import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/canopy.dart';
import '../auth/session.dart';

final nowProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// A site as its hub last described it, asked again while a screen shows it.
final siteProvider = FutureProvider.autoDispose.family<Site, String>((ref, id) {
  // Set before asking, so being offline does not stop the asking.
  final again = Timer(const Duration(seconds: 15), ref.invalidateSelf);
  ref.onDispose(again.cancel);
  return ref.watch(canopyProvider).site(id);
}, retry: (_, _) => null);

/// The Almanac by profile key. It changes with a release, not by the minute, so
/// it is kept; Riverpod asks again by itself when it cannot be loaded.
final almanacProvider = FutureProvider<Map<String, Profile>>((ref) async {
  // Another person's session must not inherit a failure to load.
  ref.watch(sessionProvider);
  return {for (final p in await ref.watch(canopyProvider).almanac()) p.key: p};
});
