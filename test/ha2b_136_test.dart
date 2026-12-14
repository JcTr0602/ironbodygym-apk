/// H-A2 (1.36) — segundo lote: 136-719, 136-720, 136-731,
/// 136-735, 136-741, 136-743. Contratos de fuente + puros.
///
/// Fuente: cola-123/hy4_ui_135_08/cruce/ENRUTADOS.md.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart' as svc;

String _src(String p) => File(p).readAsStringSync();

void main() {
  group('136-719: _filaVenta casa tolerante y pomo no nulo', () {
    test('fuente', () {
      final s = _src('lib/ui/servicios.dart');
      final i = s.indexOf('Widget _filaVenta(');
      // Ventana 1800 → 2600 (Yunque 1.37, Y4): la corrección X4-04
      // insertó el bloque de enmascarado de protegidos al inicio de
      // _filaVenta y el literal del pomo quedó a 1916 caracteres;
      // la guarda y su expresión no cambiaron.
      final t = s.substring(i, i + 2600);
      expect(t, contains('esCasaTolerante(v['));
      expect(t, contains('pomoVentaId != null'));
    });
  });

  group('136-720: topes desde el pomo efectivo', () {
    test('la múltiple re-topa m al cambiar el titular', () {
      final s = _src('lib/ui/servicios.dart');
      expect(s, contains('if (m > n) m = n;'));
      expect(s, contains('if (m > topePomos) m = topePomos;'));
    });
    test('la simple revalida contra el pomo efectivo', () {
      final s = _src('lib/ui/servicios.dart');
      final i = s.indexOf('136-720) revalidación del tope');
      expect(i, greaterThan(0));
      expect(s.substring(i, i + 700), contains('saldoPomoLocal'));
    });
  });

  group('136-731: validar antes de encolar en Servicios', () {
    test('el enum de motivos es el del servidor y se valida', () {
      expect(svc.motivosSalidaServicio,
          {'merma', 'cortesia', 'consumo_staff', 'ajuste'});
      final s = _src('lib/servicios.dart');
      expect('motivosSalidaServicio.contains(motivo)'.allMatches(s).length,
          greaterThanOrEqualTo(2));
    });
    test('sin método activo la venta simple no se abre', () {
      final s = _src('lib/ui/servicios.dart');
      final i = s.indexOf('136-731) sin método activo');
      expect(i, greaterThan(0));
    });
    test('costo de agua y de bote se validan antes de encolar', () {
      final s = _src('lib/ui/servicios_admin.dart');
      // A8b-15 (1.49): la validación vive DENTRO de cada
      // diálogo, que solo devuelve valores parseados y
      // válidos — los literales viejos («El costo del agua
      // no es válido») salieron con los errores limpios
      // compartidos; se fijan los textos vigentes de cada
      // diálogo y el mecanismo A8b-15.
      expect(s, contains('vive ahora DENTRO del diálogo (A8b-15)'));
      expect(s, contains('Escribe el costo por pomo (mayor que 0).'));
      expect(s, contains('Costo no válido: déjalo vacío o mayor que 0.'));
    });
  });

  group('136-735: comparativa mensual', () {
    test('delta null sin base y rótulo «Sin base»', () {
      final s = _src('lib/ui/comparativa_mensual.dart');
      expect(s, contains('double? get deltaPct'));
      expect(s, contains("'Sin base'"));
    });
    test('_contarActivos aplica las exclusiones canónicas', () {
      final s = _src('lib/ui/comparativa_mensual.dart');
      final i = s.indexOf('Future<int> _contarActivos(');
      final t = s.substring(i, i + 1400);
      // F-2 (1.50): _contarActivos ya no aplica las
      // exclusiones en línea — delega en el predicado
      // ÚNICO pagoFueraDeComparativa vía _pagoFueraDeActivos,
      // el mismo de la suma. Se fija la delegación y que
      // el predicado único conserva las exclusiones
      // canónicas (Casa por conjunto, anulados, cortesía).
      expect(t, contains('_pagoFueraDeActivos(p, casas, anuladosCola, prueba)'));
      final j = s.indexOf('bool pagoFueraDeComparativa(');
      expect(j, greaterThanOrEqualTo(0));
      final u = s.substring(j, j + 900);
      expect(u, contains('casas.contains(cidInt)'));
      expect(u, contains('esPagoAnulado(p, anuladosCola)'));
      expect(u, contains("'cortesia'"));
    });
  });

  group('136-741/743: Reservas', () {
    test('_errorCarga con EstadoError y reintento', () {
      final s = _src('lib/ui/reservas.dart');
      expect(s, contains('String? _errorCarga;'));
      expect(s, contains('No se pudieron cargar las reservas'));
      expect(s, contains('onReintentar: () {'));
    });
    test('_encolar revalida el vencimiento tras los awaits', () {
      final s = _src('lib/ui/reservas.dart');
      final i = s.indexOf('136-743) el VENCIMIENTO');
      expect(i, greaterThan(0));
      expect(s.substring(i, i + 900), contains('expira_en'));
    });
  });
}
