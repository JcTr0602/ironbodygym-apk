// 1.50 B1b-12: Plus/Casa y Ranking solo con datos y con destino.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('condiciones >0, destinos y ranking >=2', () {
    final s = File('lib/ui/dashboard.dart').readAsStringSync();
    expect(s, contains('(_plusVigentes ?? 0) > 0'));
    expect(s, isNot(contains('_plusVigentes != null) ...[')));
    expect(s, contains('onTap: () => _ir(const InvitadosScreen())'));
    expect(s, contains('if (_ranking.length >= 2)'));
    expect(s, contains('ComparativaEntrenadoresScreen()'));
  });
}
