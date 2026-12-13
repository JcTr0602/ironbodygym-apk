// 1.50 · F-1: la cadena histórica de meses de nómina
// solo siembra con meses REALES y su avance está
// garantizado y acotado — '2026-00', '2025-13' o un mes
// que no avanza ya no cuelgan Nómina/Mi Nómina ni
// lanzan miles de consultas.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tiempo.dart';

void main() {
  group('F-1 · esMesIsoValido', () {
    test('acepta meses reales', () {
      expect(esMesIsoValido('2026-01'), isTrue);
      expect(esMesIsoValido('2023-12'), isTrue);
      expect(esMesIsoValido('0001-01'), isTrue,
          reason: 'formato real: lo acota la cota de la '
              'cadena, no el validador');
    });

    test('rechaza meses imposibles y formatos sueltos', () {
      expect(esMesIsoValido('2026-00'), isFalse);
      expect(esMesIsoValido('2025-13'), isFalse);
      expect(esMesIsoValido('2026-1'), isFalse);
      expect(esMesIsoValido('26-01'), isFalse);
      expect(esMesIsoValido(''), isFalse);
      expect(esMesIsoValido('2026-01-15'), isFalse);
    });
  });

  group('F-1 · avanceMesCadena', () {
    test('avanza un mes, también cruzando el año', () {
      expect(avanceMesCadena('2026-01'), '2026-02');
      expect(avanceMesCadena('2026-12'), '2027-01');
    });

    test('sin avance posible devuelve null (cortar, no girar)', () {
      expect(avanceMesCadena('2026-00'), isNull);
      expect(avanceMesCadena('2025-13'), isNull);
      expect(avanceMesCadena('basura'), isNull);
      expect(avanceMesCadena(''), isNull);
    });

    test('la cota existe y es amplia pero finita', () {
      expect(kMaxMesesCadenaNomina, greaterThan(120));
      expect(kMaxMesesCadenaNomina, lessThan(1200));
    });
  });
}
