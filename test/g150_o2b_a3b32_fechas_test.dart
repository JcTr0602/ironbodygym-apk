/// 1.50 (A3b-32): `parseFechaTolerante` y el `_fecha` de
/// congelaciones_gestion usaban DateTime.tryParse a secas,
/// que NORMALIZA fechas imposibles (2026-02-31 → 3 de
/// marzo). Con la puerta fechaIsoEstricta, la fecha imposible
/// se descarta y la válida se parsea igual.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/clientes_cli.dart';
import 'package:ironbody_gym/congelaciones_gestion.dart';

void main() {
  test('parseFechaTolerante rechaza 2026-02-31 y acepta la '
      'válida', () {
    expect(parseFechaTolerante('2026-02-31'), isNull);
    expect(parseFechaTolerante('2026-02-31T10:00:00'), isNull);
    expect(parseFechaTolerante('2026-11-05'), DateTime(2026, 11, 5));
    expect(parseFechaTolerante('basura'), isNull);
    expect(parseFechaTolerante(null), isNull);
  });

  test('CongelacionGestion.fromJson: desde imposible -> null; '
      'válida -> su fecha', () {
    final mala = CongelacionGestion.fromJson({
      'id': '1',
      'cliente_id': 7,
      'desde': '2026-02-31',
      'hasta': '2026-11-10',
    });
    expect(mala.desde, isNull);
    expect(mala.hasta, DateTime.utc(2026, 11, 10));
  });
}
