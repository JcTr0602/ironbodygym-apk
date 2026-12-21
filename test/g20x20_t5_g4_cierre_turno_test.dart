// 20×20 T5 · Grupo 4 (cierre-de-turno) — grupo de la
// decisión DIVERGENTE de Jc: «Solo releer antes de
// confirmar; mantener el resto del flujo». Estos pines
// fijan la parte elegida (la relectura manda al confirmar)
// tal como vive en el código; el resto del flujo queda
// como está POR SU DECISIÓN (ver INFORME_TRAMO_05 §2).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String ruta) => File(ruta).readAsStringSync();

void main() {
  group('cierre-de-turno · la relectura antes de confirmar manda', () {
    final c = _src('lib/ui/cierre_turno.dart');

    test('tras deslizar se RECAPTURA la preparación (A9d-27)', () {
      final iDesliza = c.indexOf('confirmarDeslizando(');
      final iFresca = c.indexOf('final prepFresca = await', iDesliza);
      expect(iDesliza, greaterThan(0));
      expect(iFresca, greaterThan(iDesliza));
    });

    test('la confirmación usa la foto fresca: turnoId y forzado de prepFresca',
        () {
      expect(c.contains("turnoId: '\${prepFresca['turnoId']}'"), isTrue);
      expect(c.contains("forzado: prepFresca['limpio'] != true"), isTrue);
    });

    test('sin turno en la foto fresca, no se confirma con la vieja', () {
      final i = c.indexOf('final prepFresca = await');
      final cuerpo = c.substring(i, i + 400);
      expect(cuerpo.contains("if (prepFresca['ok'] != true)"), isTrue);
      expect(cuerpo.contains('return false;'), isTrue);
    });
  });
}
