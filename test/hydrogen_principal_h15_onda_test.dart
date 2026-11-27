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
///
/// Reconciliado en INT-E3 citando E3-G (dirección G-A):
/// _zonaPulso/_filaPulso se jubilaron y con ellos la
/// geometría que exigía el radio por posición — las
/// filas del mes ya no van pegadas a las esquinas de
/// una tarjeta: son filas mini interiores de la banda
/// DINERO (_filaMiniMes), separadas de las esquinas de
/// la banda por su propio padding, y su InkWell se
/// recorta con un radio propio uniforme (AppRadio.sm).
/// La garantía de H-15 (la onda nunca ensucia una
/// esquina redondeada) la cumple el mecanismo sucesor;
/// el cálculo por posición queda jubilado y este
/// contrato vigila que no vuelva.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();
  final demo =
      File('lib/main_demo_principal_nueva.dart').readAsStringSync();

  group('H-15: onda recortada por posición', () {
    test('_filaMiniMes recorta su onda con radio propio',
        () {
      final ini = home.indexOf('Widget _filaMiniMes({');
      final seg = home.substring(ini, ini + 1400);
      expect(seg, contains('InkWell('));
      expect(seg,
          contains('borderRadius: BorderRadius.circular(AppRadio.sm)'));
    });

    test('el radio por posición quedó jubilado con '
        '_zonaPulso', () {
      expect(home, isNot(contains('final radioPagaron')));
      expect(home, isNot(contains('final radioNeto')));
      expect(home, isNot(contains('Widget _filaPulso')));
      expect(home, isNot(contains('Widget _zonaPulso')));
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
