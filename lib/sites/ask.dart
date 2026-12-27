import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/canopy.dart';
import '../auth/session.dart';
import '../l10n/app_localizations.dart';
import '../zones/texts.dart';
import 'site_data.dart';

/// For a screen whose buttons ask the hub to do something: one at a time, and
/// it shows what the hub really did, never a guess (APP-021).
mixin AsksHub<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  String? _said;

  /// True if it was carried out.
  Future<bool> ask(
    String site,
    Future<CommandResult> Function(Canopy) command,
    String done,
  ) async {
    final s = Strings.of(context);
    setState(() {
      busy = true;
      _said = s.asking;
    });
    String said;
    var ok = false;
    try {
      final result = await command(ref.read(canopyProvider));
      ok = result.status == CommandStatus.done;
      said = resultText(s, result, done);
    } on Exception catch (e) {
      said = siteErrorText(s, e);
    }
    if (!mounted) return ok;
    ref.invalidate(siteProvider(site));
    setState(() {
      busy = false;
      _said = said;
    });
    return ok;
  }

  /// Above the buttons, so that it is seen without scrolling to it.
  Widget get answer => switch (_said) {
    final said? => Semantics(liveRegion: true, child: Text(said)),
    null => const SizedBox.shrink(),
  };
}
