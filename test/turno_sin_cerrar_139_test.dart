/// 1.39 (campo de Jc, 2026-11-23): el chip de turno de la
/// principal pinta el estado del REGISTRO — si el turno se
/// abrió y nadie lo cerró en la app, decía «Abierto ✓» a
/// cualquier hora, también pasada la hora de cierre
/// programada de la franja (la de mañana acaba a las 12:00).
/// Regla nueva: pasada esa hora con el registro abierto, el
/// chip dice «Sin cerrar» en color de alerta. Aquí se fija
/// el predicado puro (`turnoSinCerrarPasadaSuHora`) a ambos
/// lados de la hora de cierre y el cableado en home.dart.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/turnos_resolucion.dart';

Map<String, dynamic> _fila({
  String estado = 'abierto_sincronizado',
  String turno = 'manana',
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
  group('turnoSinCerrarPasadaSuHora · franja de mañana (cierra 12:00)', () {
    test('antes del cierre sigue abierto: no es «sin cerrar»', () {
      expect(
          turnoSinCerrarPasadaSuHora(_fila(), _a('2026-11-23 07:30')),
          isFalse);
      expect(
          turnoSinCerrarPasadaSuHora(_fila(), _a('2026-11-23 11:59')),
          isFalse);
    });

    test('a la hora exacta del cierre ya debió cerrar', () {
      expect(
          turnoSinCerrarPasadaSuHora(_fila(), _a('2026-11-23 12:00')),
          isTrue);
    });

    test('el caso de Jc: 12:35 con el registro abierto → sin cerrar', () {
      expect(
          turnoSinCerrarPasadaSuHora(_fila(), _a('2026-11-23 12:35')),
          isTrue);
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(estado: 'abierto_local'), _a('2026-11-23 12:35')),
          isTrue);
    });

    test('la franja con la grafía «mañana» juzga igual', () {
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(turno: 'mañana'), _a('2026-11-23 12:35')),
          isTrue);
    });
  });

  group('turnoSinCerrarPasadaSuHora · franja de tarde (cierra 20:00)', () {
    test('ambos lados de las 20:00', () {
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(turno: 'tarde'), _a('2026-11-23 19:59')),
          isFalse);
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(turno: 'tarde'), _a('2026-11-23 20:00')),
          isTrue);
    });
  });

  group('turnoSinCerrarPasadaSuHora · estados que no cambian', () {
    test('cerrado = como hoy, aunque la hora ya pasó', () {
      expect(
          turnoSinCerrarPasadaSuHora(_fila(estado: 'cerrado_sincronizado'),
              _a('2026-11-23 12:35')),
          isFalse);
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(estado: 'cerrado_local'), _a('2026-11-23 12:35')),
          isFalse);
    });

    test('no_cerrado no pasa por este predicado (su rama ya lo dice)', () {
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(estado: 'no_cerrado'), _a('2026-11-23 12:35')),
          isFalse);
    });
  });

  group('turnoSinCerrarPasadaSuHora · fechas y ventanas', () {
    test('un turno de ayer que sigue abierto está pasado de cierre', () {
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(fecha: '2026-11-23'), _a('2026-11-24 09:00')),
          isTrue);
    });

    test('sin ventana ese día no hay cierre que juzgar', () {
      // Sábado 2026-11-21: la tarde no existe.
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(turno: 'tarde', fecha: '2026-11-21'),
              _a('2026-11-21 21:00')),
          isFalse);
      // Domingo 2026-11-22: el gym no abre.
      expect(
          turnoSinCerrarPasadaSuHora(
              _fila(fecha: '2026-11-22'), _a('2026-11-22 13:00')),
          isFalse);
    });

    test('sin fecha en la fila se juzga contra el día de ahora', () {
      final sinFecha = _fila()..remove('fecha_turno');
      expect(
          turnoSinCerrarPasadaSuHora(sinFecha, _a('2026-11-23 12:35')),
          isTrue);
      expect(
          turnoSinCerrarPasadaSuHora(sinFecha, _a('2026-11-23 11:00')),
          isFalse);
    });
  });

  test('home.dart: el chip aplica el predicado con el reloj de la casa', () {
    final home = File('lib/ui/home.dart').readAsStringSync();
    expect(home.contains('turnoSinCerrarPasadaSuHora(t, ahoraHabana())'),
        isTrue,
        reason: 'el chip juzga el pasado de cierre con ahoraHabana()');
    // «Sin cerrar» en alerta existe dos veces: la rama
    // no_cerrado de siempre y la nueva de abierto pasado
    // de cierre.
    expect("('Sin cerrar', AppColores.alerta)".allMatches(home).length,
        greaterThanOrEqualTo(2));
    // El orden dentro de la rama de abierto: primero el
    // juicio de hora, después el «Abierto ✓» de siempre.
    final iSin = home.indexOf('turnoSinCerrarPasadaSuHora');
    final iAbierto = home.indexOf("('Abierto ✓ \$horaAp'");
    expect(iSin, greaterThanOrEqualTo(0));
    expect(iAbierto, greaterThan(iSin));
  });
}
