/// 1.39 (Hydrogen H-13 b/c, adjudicado PARCIAL): el lote
/// de _cargar corría en cada carga dos trabajos cuyo
/// resultado jamás se leía — el índice 6
/// (actividadNoLeidas: SharedPreferences, getMeta y, para
/// no-dueño, el espejo entero de clientes) y el índice 22
/// (conteosDeBuscar sobre todo el padrón filtrado, cuyo
/// consumidor se jubiló en la 1.35).
///
/// La corrección sigue el precedente de los huecos 11 y
/// 21 del mismo lote: el hueco se conserva (los índices
/// 7-23 no se mueven) y el trabajo desaparece — el 22 ni
/// siquiera era perezoso: el Future.value evaluaba su
/// argumento igual.
///
/// Verificación: contratos de fuente sobre el lote.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();

  group('H-13: el lote ya no trabaja para nada', () {
    test('el índice 6 ya no llama a actividadNoLeidas', () {
      expect(home, isNot(contains('actividadNoLeidas(), // 6')));
      expect(home, contains('Future.value(0), // 6'));
    });

    test('el índice 22 ya no calcula conteosDeBuscar', () {
      expect(home, isNot(contains("conteosDeBuscar(activosPre")));
      expect(home, contains('Future.value(0), // 22'));
    });

    test('ningún consumidor lee res[6] ni res[22]', () {
      expect(home, isNot(contains('res[6] as')));
      expect(home, isNot(contains('res[22] as')));
      expect(home, isNot(contains('= res[6];')));
      expect(home, isNot(contains('= res[22];')));
    });
  });
}
