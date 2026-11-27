/// 1.39 (Hydrogen H-02, adjudicado CONFIRMADO): la zona
/// «Tu mes» solo desaparecía si AMBAS métricas eran
/// cero; con una en cero, su fila se pintaba igual como
/// fila de datos («0» o «—») al lado de la que sí traía
/// cifra — contra la regla de la casa de que las filas
/// en cero no aparecen.
///
/// La corrección: la zona se parte por fila. Cada fila
/// existe si su métrica trae cifra o si su lectura
/// falló (un fallo no es un cero: la fila se pinta y su
/// detalle lo dice); el divisor solo vive entre dos
/// filas presentes. La compuerta de la zona ya exigía
/// que al menos una fila exista.
///
/// Verificación: contratos de fuente sobre _zonaPulso.
///
/// Reconciliado en INT-E3 citando E3-G (dirección G-A):
/// _zonaPulso y _filaPulso se jubilaron; las filas de
/// «Tu mes» viven ahora como pie de la banda DINERO
/// (_bandaDinero), con la misma compuerta por fila y el
/// mismo divisor solo entre dos filas presentes. Los
/// contratos se re-anclan a la superficie sucesora sin
/// cambiar ninguna garantía.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = File('lib/ui/home.dart').readAsStringSync();
  final ini = home.indexOf('Widget _bandaDinero()');
  final fin = home.indexOf('Widget _cifraCobradoBanda', ini);
  final zona = home.substring(ini, fin);

  group('H-02: «Tu mes» se parte por fila', () {
    test('cada fila se compuerta por su métrica', () {
      expect(
          zona,
          contains('final mostrarPagaron = '
              '_pagaronMes > 0 || _pagaronMesSinLeer;'));
      expect(
          zona,
          contains('final mostrarNeto =\n'
              '        _pagoEntrenadoresNeto > 0 || '
              '_pagoEntrenadoresNetoSinLeer;'));
      expect(zona, contains('if (mostrarPagaron)'));
      expect(zona, contains('if (mostrarNeto)'));
    });

    test('el divisor solo vive entre dos filas', () {
      expect(zona, contains('if (mostrarPagaron && mostrarNeto)'));
    });
  });
}
