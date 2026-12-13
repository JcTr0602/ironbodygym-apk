/// 1.50 (B4d-11) — test de criterio: color de acción neutro
/// para las categorías de dinero y helper único de inicial
/// usado también en espera/error de la foto.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('actividad: superficie neutra + inicial única', () {
    final s = File('lib/ui/actividad.dart').readAsStringSync();
    expect(s.contains('String inicialAvatarActividad('), isTrue);
    expect(s.contains('Widget avatarInicialActividad('), isTrue);
    expect(
        s.contains("if (accion.contains('pago')) return AppColores.naranja;"),
        isFalse);
    expect(s.contains('avatarInicialActividad(nombreF, widget.color)'),
        isTrue);
  });
}
