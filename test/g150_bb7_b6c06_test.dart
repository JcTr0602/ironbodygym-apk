/// 1.50 (B6c-06, CONFIRMADA) — los extremos de tracking
/// quedan declarados como tokens con sus valores
/// vigentes (display -0,5 · cifra -0,25 · panel 1,6).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('B6c-06: tracking declarado, valores intactos', () {
    expect(AppTexto.trackingDisplay, -0.5);
    expect(AppTexto.trackingCifra, -0.25);
    expect(AppTexto.trackingPanel, 1.6);
    expect(AppTexto.display.letterSpacing, AppTexto.trackingDisplay);
    expect(AppTexto.metrica.letterSpacing, AppTexto.trackingCifra);
    expect(AppTexto.cabeceraPanel.letterSpacing, AppTexto.trackingPanel);
  });
}
