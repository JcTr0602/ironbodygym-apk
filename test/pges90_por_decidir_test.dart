/// P-GES-90 (Gestión 1.48): «Todo al día» de Por Decidir
/// exige TODAS las fuentes verificadas — incidencias
/// incluidas (patrón P-GES-08) — y el parseo de importes de
/// la ruta de dinero es defensivo.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/por_decidir.dart';

void main() {
  group('P-GES-90 · titularPorDecidir con incidencias sin verificar', () {
    test('todo en cero y verificado, pero incidencias SIN verificar: '
        'NO es «Todo al día»', () {
      final t = titularPorDecidir(
        locales: 0,
        remotasEfectivas: const ConteosRemotosPorDecidir(
            vales: 0, plus: 0, comunidad: 0),
        remotasVerificadasAhora: true,
        localesOk: true,
        incidenciasVerificadas: false,
        arqueos: 0,
      );
      expect(t.todoAlDia, isFalse);
    });

    test('con incidencias verificadas y todo en cero: «Todo al día»', () {
      final t = titularPorDecidir(
        locales: 0,
        remotasEfectivas: const ConteosRemotosPorDecidir(
            vales: 0, plus: 0, comunidad: 0),
        remotasVerificadasAhora: true,
        localesOk: true,
        incidenciasVerificadas: true,
        arqueos: 0,
      );
      expect(t.todoAlDia, isTrue);
    });
  });

  group('P-GES-90 · montoArqueoPorDecidir (parseo defensivo)', () {
    test('num pasa tal cual', () {
      expect(montoArqueoPorDecidir(1500), 1500);
      expect(montoArqueoPorDecidir(250.5), 250.5);
    });
    test('texto numérico se parsea (coma o punto)', () {
      expect(montoArqueoPorDecidir('1500'), 1500);
      expect(montoArqueoPorDecidir('250,5'), 250.5);
    });
    test('basura o ausencia vale NULL («no consta»), sin '
        'reventar — 20×20 T3 · S01-227: ya no es un 0 '
        'indistinguible del cero verificado', () {
      expect(montoArqueoPorDecidir(null), isNull);
      expect(montoArqueoPorDecidir('abc'), isNull);
      expect(montoArqueoPorDecidir(const {'x': 1}), isNull);
    });
  });
}
