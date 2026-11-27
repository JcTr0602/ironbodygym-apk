/// ACT-IMPL-17 y ACT-IMPL-11 (frente Actividad):
///
/// - 17 (H9.3): lineaDetalleActividad retira la tasa sea
///   cual sea su valor («(tasa 880)» fuera) y ya no borra
///   los paréntesis numéricos del nombre de un producto
///   («Whey (500 g)» dentro); el paréntesis del precio
///   «(N c/u)» sigue saliendo entero.
/// - 11 (H5.1): tsEnRangoHabana juzga un ts SIN zona como
///   hora de pared habanera siempre (sus campos tal cual),
///   y uno CON zona como instante convertido.
/// - 11 (H5.2): el periodo anterior de un rango se calcula
///   por calendario: sin el segundo fantasma de las
///   23:59:59 del día previo ni deriva de DST.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  group('ACT-IMPL-17 · lineaDetalleActividad', () {
    test('la tasa sale con cualquier valor, no solo «tasa 1»', () {
      expect(
        lineaDetalleActividad(
          'Pre Entreno x1 — 30 USD (tasa 880) · stock 4'
          ' · Cliente externo (vía APK)',
          'Venta suplemento',
        ),
        'Pre Entreno x1 · stock 4 · Cliente externo',
      );
      expect(
        lineaDetalleActividad(
          'Pre Entreno x1 — 30 USD (tasa 400) · stock 4 (vía APK)',
          'Venta suplemento',
        ),
        'Pre Entreno x1 · stock 4',
      );
    });

    test('el nombre del producto conserva su paréntesis', () {
      expect(
        lineaDetalleActividad(
          'Whey (500 g) x2 — 300 CUP · stock 7 (vía APK)',
          'Venta suplemento',
        ),
        'Whey (500 g) x2 · stock 7',
      );
      expect(
        lineaDetalleActividad(
          'Whey (500) x1 — 100 CUP (vía APK)',
          'Venta suplemento',
        ),
        'Whey (500) x1',
      );
    });

    test('el formato nuevo de venta «(precio c/u) = total» '
        'queda limpio', () {
      expect(
        lineaDetalleActividad(
          'Whey x3 (100 c/u) = 300 CUP · stock 19 (vía APK)',
          'Venta suplemento',
        ),
        'Whey x3 · stock 19',
      );
    });

    test('lo de siempre no cambia: (tasa 1) y (RC)', () {
      expect(
        lineaDetalleActividad(
          'Ronnie Coleman (RC) x1 — 30 USD (tasa 1) · stock 19'
          ' · Cliente externo (vía APK)',
          'Venta suplemento',
        ),
        'Ronnie Coleman (RC) x1 · stock 19 · Cliente externo',
      );
    });
  });

  group('ACT-IMPL-11 · tsEnRangoHabana', () {
    final ini = DateTime(2026, 11, 8);
    final fin = DateTime(2026, 11, 8, 23, 59, 59);

    test('un ts sin zona se juzga por sus campos escritos '
        '(pared habanera), no convertido', () {
      // Escrito 23:30 del día 8: dentro, aunque un instante
      // UTC 23:30 sería ya el día 9 en La Habana... y un
      // instante en otra zona se correría al convertirlo.
      expect(tsEnRangoHabana('2026-11-08 23:30:00', ini, fin),
          isTrue);
      expect(tsEnRangoHabana('2026-11-08 00:15:00', ini, fin),
          isTrue);
      expect(tsEnRangoHabana('2026-11-07 23:59:59', ini, fin),
          isFalse);
      expect(tsEnRangoHabana('2026-11-09 00:00:00', ini, fin),
          isFalse);
    });

    test('un ts con zona sigue convirtiéndose a La Habana', () {
      // 2026-11-09T04:30Z = 2026-11-08 23:30 Habana: dentro.
      expect(tsEnRangoHabana('2026-11-09T04:30:00Z', ini, fin),
          isTrue);
      // Con offset explícito: 2026-11-08T23:30-05:00 es el
      // mismo instante: dentro.
      expect(
          tsEnRangoHabana('2026-11-08T23:30:00-05:00', ini, fin),
          isTrue);
      // 2026-11-08T01:30+02:00 = 2026-11-07 18:30 Habana: fuera.
      expect(
          tsEnRangoHabana('2026-11-08T01:30:00+02:00', ini, fin),
          isFalse);
    });

    test('crucero de DST de marzo: el ts sin zona no se mueve', () {
      // DST habanero 2026: el 8 de marzo a las 02:00 la pared
      // salta a las 03:00. Un ts escrito 01:30 de ese día es
      // pared y cae en su día, sin huecos ni duplicados.
      final iniD = DateTime(2026, 3, 8);
      final finD = DateTime(2026, 3, 8, 23, 59, 59);
      expect(tsEnRangoHabana('2026-03-08 01:30:00', iniD, finD),
          isTrue);
      expect(tsEnRangoHabana('2026-03-08 03:30:00', iniD, finD),
          isTrue);
      expect(tsEnRangoHabana('2026-03-07 23:59:59', iniD, finD),
          isFalse);
      // El instante real 06:30Z = 01:30 EST (antes del salto).
      expect(tsEnRangoHabana('2026-03-08T06:30:00Z', iniD, finD),
          isTrue);
      // 07:30Z = 03:30 EDT (después del salto): también el 8.
      expect(tsEnRangoHabana('2026-03-08T07:30:00Z', iniD, finD),
          isTrue);
    });
  });

  group('ACT-IMPL-11 · rangoAnteriorActividad (rango)', () {
    test('rango de 1 día: el anterior es SOLO su víspera', () {
      final r = rangoAnteriorActividad('rango', DateTime(2026, 11, 26),
          rangoIni: DateTime(2026, 11, 20),
          rangoFin: DateTime(2026, 11, 20))!;
      expect(r.$1, DateTime(2026, 11, 19));
      expect(r.$2, DateTime(2026, 11, 19, 23, 59, 59));
      expect(r.$3, '1 días previos');
      // El fantasma: las 23:59:59 del 18 ya NO entran.
      expect(
          tsEnRangoHabana('2026-11-18 23:59:59', r.$1, r.$2),
          isFalse);
      expect(
          tsEnRangoHabana('2026-11-19 23:59:59', r.$1, r.$2),
          isTrue);
    });

    test('rango de 7 días cruzando de mes: calendario exacto', () {
      final r = rangoAnteriorActividad('rango', DateTime(2026, 11, 26),
          rangoIni: DateTime(2026, 11, 3),
          rangoFin: DateTime(2026, 11, 9))!;
      expect(r.$1, DateTime(2026, 10, 27));
      expect(r.$2, DateTime(2026, 11, 2, 23, 59, 59));
      // Sin aserción de Duration: la ventana cruza el cambio
      // de hora del 1-nov y la duración en instantes incluye
      // la hora repetida; lo adjudicado son los campos de
      // calendario (inicio y fin de arriba).
    });

    test('rango sobre el DST de marzo: sin deriva de 24 h', () {
      // Ventana 9–15 de marzo 2026 (el salto es el 8): el
      // anterior es 2–8 de marzo por calendario.
      final r = rangoAnteriorActividad('rango', DateTime(2026, 3, 20),
          rangoIni: DateTime(2026, 3, 9),
          rangoFin: DateTime(2026, 3, 15))!;
      expect(r.$1, DateTime(2026, 3, 2));
      expect(r.$2, DateTime(2026, 3, 8, 23, 59, 59));
    });

    test('sin rango elegido: null, como hoy', () {
      expect(rangoAnteriorActividad('rango', DateTime(2026, 11, 26)),
          isNull);
    });
  });
}
