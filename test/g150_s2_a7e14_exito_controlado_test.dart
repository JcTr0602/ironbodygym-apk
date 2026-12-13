// 1.50 A7e-14: éxito controlado en dinero; el gesto solo consiente.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('confirmarDeslizando usa soloConsentimiento (su true es el gesto)',
      () {
    final s = File('lib/ui/primitivas.dart').readAsStringSync();
    expect(s, contains('this.soloConsentimiento = false'));
    final i = s.indexOf('Future<bool> confirmarDeslizando');
    expect(s.substring(i, i + 2600), contains('soloConsentimiento: true'));
    // En ese modo _confirmar no pinta ✓ ni háptica de éxito.
    expect(s, contains('!widget.soloConsentimiento'));
  });
  test('las hojas de liquidar usan la prop exito controlada', () {
    for (final f in [
      'lib/ui/hoja_liquidar.dart',
      'lib/ui/hoja_liquidar_arqueo.dart',
    ]) {
      final s = File(f).readAsStringSync();
      expect(s, contains('exito: _exitoLiquidar'), reason: f);
      expect(s, contains('_exitoLiquidar = true'), reason: f);
      expect(s, contains('_exitoLiquidar = false'), reason: f);
    }
  });
  test('las hojas de consentimiento con pop no celebran éxito', () {
    for (final f in [
      'lib/ui/arqueo.dart',
      'lib/ui/ficha.dart',
      'lib/ui/recogida.dart',
      'lib/ui/versiones_apps.dart',
    ]) {
      expect(File(f).readAsStringSync(),
          contains('soloConsentimiento: true'),
          reason: f);
    }
  });
}
