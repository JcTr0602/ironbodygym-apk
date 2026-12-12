// 1.50 · A2-17·A — las sondas iniciales de los tres helpers de
// pagos respetan relanzarErrores (M4B-14): ningún catch temprano
// sobre sqlite_master/PRAGMA devuelve en silencio con la
// política activa.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/localdb.dart').readAsStringSync();

  String cuerpo(String firma) {
    final i = src.indexOf(firma);
    expect(i, greaterThanOrEqualTo(0), reason: 'no se encontró $firma');
    final resto = src.substring(i);
    final fin = resto.indexOf('\n  static ', 10);
    return fin < 0 ? resto : resto.substring(0, fin);
  }

  for (final firma in [
    '_crearIndicesPagosSiExiste',
    '_backfillColumnasPagos',
    '_backfillEntregadoDiaPagos',
  ]) {
    test('$firma: la sonda relanza con relanzarErrores', () {
      final c = cuerpo('static Future<void> $firma');
      expect(c, contains('relanzarErrores && !_esErrorBenignoMigracion(e)'));
      expect(c, contains('rethrow'));
      // La sonda ya no es un catch(_) { return; } a secas.
      final sonda = c.substring(0, c.indexOf('if (t.isEmpty) return;') + 30);
      expect(sonda, isNot(contains('catch (_)')));
    });
  }
}
