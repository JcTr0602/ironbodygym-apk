/// 1.39 (Hydrogen H-15, adjudicado CONFIRMADO): la onda
/// del InkWell de las filas de «Tu mes» se salía por las
/// esquinas redondeadas de la tarjeta (la Tarjeta no
/// recorta a sus descendientes): la fila de arriba
/// ensuciaba las esquinas superiores y la de abajo, las
/// inferiores.
///
/// La corrección: cada fila lleva el borderRadius de su
/// posición (arriba / abajo / todo si va sola), calculado
/// en _zonaPulso según qué filas se pinten — y lo mismo
/// en el TuMesDemo del demo.
///
/// Verificación: contratos de fuente sobre home.dart y
/// el demo.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();
  final demo =
      File('lib/main_demo_principal_nueva.dart').readAsStringSync();

  group('H-15: onda recortada por posición', () {
    test('_filaPulso lleva el radio a su InkWell', () {
      final ini = home.indexOf('Widget _filaPulso({');
      final seg = home.substring(ini, ini + 1400);
      expect(seg, contains('required BorderRadius radio'));
      expect(seg, contains('borderRadius: radio'));
    });

    test('_zonaPulso calcula el radio por posición', () {
      expect(home, contains('final radioPagaron = mostrarNeto'));
      expect(home, contains('final radioNeto = mostrarPagaron'));
      expect(home, contains('radio: radioPagaron'));
      expect(home, contains('radio: radioNeto'));
    });

    test('el TuMesDemo del demo hace lo mismo', () {
      final ini = demo.indexOf('class TuMesDemo');
      final seg = demo.substring(ini, ini + 2600);
      expect(seg, contains('borderRadius: radio'));
      expect(seg, contains('topLeft: Radius.circular(AppRadio.lg)'));
      expect(
          seg, contains('bottomLeft: Radius.circular(AppRadio.lg)'));
    });
  });
}
