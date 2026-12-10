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
    test('basura o ausencia vale 0 para pintar, sin reventar', () {
      expect(montoArqueoPorDecidir(null), 0);
      expect(montoArqueoPorDecidir('abc'), 0);
      expect(montoArqueoPorDecidir(const {'x': 1}), 0);
    });
  });
}
