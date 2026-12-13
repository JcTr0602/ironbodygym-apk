import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/nomina_calc.dart';

void main() {
  test('A9b-16: un nombre vacío no bloquea el válido posterior', () {
    final m = NominaCalc.tidsConComisionServicio([
      {'registrado_por': 111, 'registrado_por_nombre': ''},
      {'registrado_por': 111, 'registrado_por_nombre': 'Duany'},
    ], const []);
    expect(m[111], 'Duany');
  });
  test('A9b-16: el primer nombre válido no lo pisa otro posterior', () {
    final m = NominaCalc.tidsConComisionServicio([
      {'registrado_por': 111, 'registrado_por_nombre': 'Duany'},
      {'registrado_por': 111, 'registrado_por_nombre': 'Otro'},
    ], const []);
    expect(m[111], 'Duany');
  });
}
