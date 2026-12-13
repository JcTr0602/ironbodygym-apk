// 1.50 (A3a-02): los RegExp de negocio.dart se elevan a
// static/final de archivo (solo la elevación: NO se
// construyen las columnas normalizadas indexadas). El
// comportamiento de las funciones que los usan no cambia.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';

void main() {
  test('A3a-02 · sanitizarTelefono sigue limpiando igual', () {
    expect(sanitizarTelefono('+53 5819 1577'), '58191577');
    expect(sanitizarTelefono('5819-1577'), '58191577');
    expect(sanitizarTelefono('abc'), isNull);
  });

  test('A3a-02 · fechaNacDeCarnet sigue extrayendo igual', () {
    // Carnet cubano: AAMMDD en los 6 primeros dígitos.
    expect(fechaNacDeCarnet('95102012345'), isNotNull);
    expect(fechaNacDeCarnet('sin digitos'), isNull);
  });
}
