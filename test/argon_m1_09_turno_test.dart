/// 1.39 (Argón M1-09): `turnoSinCerrarPasadaSuHora`
/// juzgaba TODA franja que no contuviera «tard» contra el
/// cierre de la MAÑANA (12:00): una franja «noche» —que
/// `_nombreTurno` contempla y cuyas filas viejas existen
/// en campo— o una cadena vacía se declaraban «sin
/// cerrar» desde el mediodía sin tener cierre programado
/// propio. La franja ahora se reconoce explícita
/// (mañana/tarde) y cualquier otra devuelve false: sin
/// ventana no hay cierre que juzgar por esta vía.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/turnos_resolucion.dart';

Map<String, dynamic> _fila({
  String estado = 'abierto_sincronizado',
  required String turno,
  String fecha = '2026-11-23', // lunes
}) =>
    {
      'estado': estado,
      'turno': turno,
      'fecha_turno': fecha,
      'hora_apertura': '$fecha 07:03:00',
    };

DateTime _a(String iso) => DateTime.parse(iso);

void main() {
  test('franja «noche»: no se juzga contra las 12:00', () {
    expect(
        turnoSinCerrarPasadaSuHora(
            _fila(turno: 'noche'), _a('2026-11-23 13:00')),
        isFalse,
        reason: 'en la base caía en la rama de mañana y '
            'devolvía true: «sin cerrar» falso desde el '
            'mediodía');
    expect(
        turnoSinCerrarPasadaSuHora(
            _fila(turno: 'noche'), _a('2026-11-23 23:30')),
        isFalse);
  });

  test('franja vacía o desconocida: tampoco', () {
    expect(
        turnoSinCerrarPasadaSuHora(
            _fila(turno: ''), _a('2026-11-23 13:00')),
        isFalse);
    expect(
        turnoSinCerrarPasadaSuHora(
            _fila(turno: 'madrugada'), _a('2026-11-23 13:00')),
        isFalse);
  });

  test('controles: mañana y tarde juzgan como siempre', () {
    expect(
        turnoSinCerrarPasadaSuHora(
            _fila(turno: 'manana'), _a('2026-11-23 12:30')),
        isTrue);
    expect(
        turnoSinCerrarPasadaSuHora(
            _fila(turno: 'mañana'), _a('2026-11-23 12:35')),
        isTrue);
    expect(
        turnoSinCerrarPasadaSuHora(
            _fila(turno: 'tarde'), _a('2026-11-23 20:30')),
        isTrue);
    expect(
        turnoSinCerrarPasadaSuHora(
            _fila(turno: 'tarde'), _a('2026-11-23 19:59')),
        isFalse);
  });
}
