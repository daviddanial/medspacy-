// Fix 17 — drag a SlideToConfirm all the way, the way a driver does it.
import 'package:flutter_test/flutter_test.dart';

Future<void> slideToConfirm(WidgetTester t, Finder slider, {bool settle = true}) async {
  await t.ensureVisible(slider);
  await t.pumpAndSettle();
  final r = t.getRect(slider);
  // grab the knob at the left end and pull it past the right end
  await t.dragFrom(Offset(r.left + r.height / 2, r.center.dy), Offset(r.width, 0));
  if (settle) await t.pumpAndSettle();
}
