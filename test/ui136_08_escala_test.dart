/// UI136-08 (adjudicación ARGON-136-UI, hallazgo H7; compañera
/// de la fila abierta 136-126, sin duplicarla): con la escala
/// de letra a 1,45× estos sitios cortaban texto o dejaban los
/// números tocando los bordes. La pata del KPI de Estadísticas
/// se cerró en UI136-06 (FittedBox + tabulares).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String p) => File(p).readAsStringSync();

String _tramo(String s, String marca, int chars) {
  final i = s.indexOf(marca);
  expect(i, greaterThanOrEqualTo(0), reason: 'no aparece $marca');
  return s.substring(i, i + chars);
}

void main() {
  group('UI136-08 · Hub de turnos', () {
    final s = _src('lib/ui/hub_turnos.dart');
    test('la línea de tiempo crece con la escala de letra', () {
      final t = _tramo(s, 'Widget _lineaDeTiempo()', 4200);
      expect(t.contains('textScalerOf'), isTrue);
      expect(t.contains('height: 34,'), isFalse,
          reason: 'la altura fija de 34 no vuelve');
    });
    test('la caja del día encoge su cifra con FittedBox', () {
      // 1.48 (F3B-16, ADJ_F3_AREA): la rejilla semanal de
      // celdas de 36 dp con FittedBox se jubiló — la semana
      // son 7 FILAS de día con ranuras ≥56 dp y nombre
      // completo. La garantía de UI136-08 (la cifra/texto no
      // se corta con la escala de letra) se re-apunta al
      // mecanismo nuevo: ranura de altura mínima 56 que crece
      // con el contenido, sin caja fija de 36.
      final t = _tramo(s, 'Widget _filaDiaSemana(', 5200);
      expect(t.contains('minHeight: 56'), isTrue,
          reason: 'la ranura del día nace de 56 dp y crece '
              'con la escala de letra (F3B-16)');
      expect(t.contains('width: 36'), isFalse,
          reason: 'la caja fija de 36 dp de la rejilla vieja '
              'se fue con F3B-16');
    });
  });

  group('UI136-08 · Control de acceso', () {
    final s = _src('lib/ui/control_acceso.dart');
    test('el chip-filtro respira y su valor no se corta', () {
      // 1.38 (integración): DES-TU-09 convirtió la
      // tarjeta-filtro de ancho fijo (120 + FittedBox) en un
      // chip de una línea de tamaño intrínseco — el valor ya
      // no puede cortarse contra una caja fija porque la caja
      // crece con el contenido. La garantía de UI136-08 se
      // re-apunta al mecanismo nuevo con la misma intención.
      final t = _tramo(s, 'Widget _tarjetaFiltro(', 2400);
      expect(t.contains('MainAxisSize.min'), isTrue,
          reason: 'el chip es intrínseco: crece con su valor');
      expect(t.contains('width: 120'), isFalse,
          reason: 'el ancho fijo de la tarjeta vieja se fue '
              'con DES-TU-09');
    });
    test('la fila deja el chip en el subtítulo, no en el trailing',
        () {
      // 1.52: la cura offline añadió el chip «Pendiente de
      // aplicar» en el mismo subtítulo y 'trailing:' quedó a
      // ~2929 caracteres; la ventana se amplía a 3400 sin
      // cambiar lo que se afirma (chip entre subtitle y
      // trailing).
      final t = _tramo(s, 'Widget _filaAcceso(', 3400);
      final iSub = t.indexOf('subtitle:');
      final iChip = t.indexOf('ChipEstado.semantico');
      final iTrail = t.indexOf('trailing:');
      expect(iSub, greaterThanOrEqualTo(0));
      expect(iChip, greaterThan(iSub));
      expect(iChip, lessThan(iTrail),
          reason: 'el chip vive en el subtítulo; el trailing '
              'queda para los botones icono');
    });
  });

  group('UI136-08 · Estadísticas de servicios', () {
    test('_barra sin ancho fijo y valor a dos líneas', () {
      final s = _src('lib/ui/servicios_estadisticas.dart');
      final t = _tramo(s, 'Widget _barra(', 1600);
      expect(t.contains('width: 92'), isFalse);
      expect(t.contains('maxLines: 2'), isTrue);
    });
  });

  group('UI136-08 · Nómina y Ficha', () {
    test('la fila de tarifa se envuelve en Wrap', () {
      // 1.41 (integración): la tarifa SALIÓ de Nómina —
      // adjudicación A1 de la revisión de nómina: se
      // edita en Ajustes (grupo «Nómina»), escribiendo la
      // misma clave compartida. El contrato (la fila del
      // campo es un Wrap con su rótulo íntegro, para que
      // la escala de letra grande no la rompa) se sigue
      // fijando, en su nueva casa.
      final s = _src('lib/ui/ajustes.dart');
      final i = s.indexOf("'CUP por cada cliente que pagó:'");
      expect(i, greaterThanOrEqualTo(0));
      // El Wrap abre la fila justo antes del rótulo.
      final t = s.substring(i - 800 < 0 ? 0 : i - 800, i);
      expect(t.contains('Wrap('), isTrue);
    });
    test('el «Pagado hasta» editable lleva Expanded', () {
      final s = _src('lib/ui/ficha.dart');
      final i = s.indexOf("'Pagado hasta: —'");
      expect(i, greaterThanOrEqualTo(0));
      final antes = s.substring(i - 600, i);
      expect(antes.contains('Expanded('), isTrue);
    });
  });
}
