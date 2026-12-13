// 1.50 S2-3 (A10-18·l): el push del anuncio solo sale
// tras el guardado explícito (viaja en el snapshot del
// guardado) y el interruptor se bloquea mientras se envía.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('A10-18·l · push tras guardado y botón bloqueado', () {
    final src = File('lib/ui/panel_anuncios.dart').readAsStringSync();
    expect(
        src.contains(
            'onChanged: _guardando || (_esEdicion && !_republicar)'),
        isTrue);
    // El push viaja en el payload del guardado, no en el
    // toque del interruptor.
    expect(src.contains("'p_enviar_push': d.enviarPush"), isTrue);
  });
}
