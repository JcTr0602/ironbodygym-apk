/// 1.50 (A3a-20): quedaban casts duros `c['pagado_hasta'] as
/// String?` en acceso/vencenHoy/atrasados y `(casa as num?)`
/// en la revalidación de servicios y sus hermanos: un valor
/// no canónico lanzaba TypeError. Ahora leen con
/// pagadoHastaTexto / LocalDb.intTol.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  test('accesoEfectivoVigente no lanza con pagado_hasta numérico',
      () {
    // Antes: TypeError por el cast `as String?`.
    expect(
        accesoEfectivoVigente(
            {'pagado_hasta': 20261231}, '2026-12-01'),
        isTrue);
    expect(
        accesoEfectivoVigente(
            {'pagado_hasta': '2026-12-31'}, '2026-12-01'),
        isTrue);
    expect(
        accesoEfectivoVigente(
            {'pagado_hasta': '2026-11-01'}, '2026-12-01'),
        isFalse);
    expect(accesoEfectivoVigente({}, '2026-12-01'), isFalse);
  });

  test('vencenHoy no lanza con pagado_hasta no-texto en la foto',
      () async {
    final res = await vencenHoy(activosPre: [
      {'id': 1, 'nombre': 'X', 'pagado_hasta': 20261212},
      {'id': 2, 'nombre': 'Y', 'pagado_hasta': true},
    ], congeladosPre: const {});
    expect(res, isA<List>());
  });

  test('intTol: la lectura de casa tolera texto y degrada bool',
      () {
    expect(LocalDb.intTol(1), 1);
    expect(LocalDb.intTol('1'), 1);
    expect(LocalDb.intTol(true), isNull);
    expect(LocalDb.intTol(null), isNull);
  });
}
