/// Carril corr139-tienda · Nº17 (G2-04): montos de tarifa.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/ui/tarifas_especiales.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Nº17 G2-04 · montos de tarifa con el formato de la '
      'casa', () {
    String? errorCon({String efectivo = '', String transfer = ''}) =>
        errorValidacionTarifaEspecial(
          nombre: 'Kevin 1000',
          efectivo: efectivo,
          transfer: transfer,
          desde: '2026-11-01',
          hasta: '',
          motivo: 'pacto',
        );

    test('«1.500» vale como monto (punto de miles de la casa), '
        'no como 1,5', () {
      expect(parseMontoEditable('1.500'), 1500);
      expect(errorCon(efectivo: '1.500'), isNull);
    });

    test('un monto ilegible es error visible aunque el otro '
        'método sea válido (nunca «sin especial» en silencio)',
        () {
      final e = errorCon(efectivo: 'abc', transfer: '2.500');
      expect(e, isNotNull);
      expect(e, contains('no se entiende'));
      expect(
          campoErrorTarifaEspecial(
            nombre: 'Kevin 1000',
            efectivo: 'abc',
            transfer: '2.500',
            desde: '2026-11-01',
            hasta: '',
            motivo: 'pacto',
          ),
          'montos');
    });

    test('un monto vacío sigue siendo «sin especial» legítimo '
        'si el otro método trae monto', () {
      expect(errorCon(efectivo: '', transfer: '2.500'), isNull);
    });
  });

}
