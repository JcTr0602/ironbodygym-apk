/// 1.50 (A3b-24): `diasCalendarioHabana` restaba medianoches
/// LOCALES (el día DST de 23 h truncaba) y
/// `fotoDecisionCongelacion` sumaba Duration(days:) y
/// recortaba el rango invertido a 0. Ahora: medianoches UTC,
/// suma por calendario y rango invertido = null.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/clientes_cli.dart';

void main() {
  test('diasCalendarioHabana cuenta días de calendario '
      'cruzando el cambio DST de marzo', () {
    final desde = DateTime.parse('2026-03-07T12:00:00-05:00');
    final hasta = DateTime.parse('2026-03-09T12:00:00-04:00');
    expect(diasCalendarioHabana(desde, hasta), 2);
    expect(diasCalendarioHabana(desde, desde), 0);
    expect(diasCalendarioHabana(hasta, desde), -2);
  });

  test('fotoDecisionCongelacion: rango invertido -> dias null; '
      'rango normal suma por calendario', () {
    final invertida = fotoDecisionCongelacion({
      'desde': '2026-11-10',
      'hasta': '2026-11-05',
      'pagado_hasta': '2026-11-20',
    });
    expect(invertida.diasDevolver, isNull);
    expect(invertida.pagadoHastaResultante, isNull);

    final normal = fotoDecisionCongelacion({
      'desde': '2026-11-05',
      'hasta': '2026-11-07',
      'pagado_hasta': '2026-11-20',
    });
    expect(normal.diasDevolver, 3);
    expect(normal.pagadoHastaResultante, DateTime(2026, 11, 23));
  });
}
