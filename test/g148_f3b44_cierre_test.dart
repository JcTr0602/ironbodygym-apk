import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/cierre_mes.dart';

/// F3B-44 · Cierres: el motivo del bloqueo se lee sobre el
/// botón deshabilitado.
void main() {
  PasoCierreMes paso(String id, String titulo,
          {bool verificado = false,
          String detalle = 'detalle',
          List<String> bloqueos = const []}) =>
      PasoCierreMes(
        id: id,
        titulo: titulo,
        detalle: detalle,
        verificado: verificado,
        esManual: false,
        bloqueos: bloqueos,
      );

  group('F3B-44 · motivoBloqueoCierre', () {
    test('nombra el primer paso sin verificar y su primer bloqueo', () {
      final e = EstadoCierreMes(pref: '2026-12', cerradoEn: null, pasos: [
        paso('a', 'Cola', verificado: true),
        paso('b', 'Nómina',
            bloqueos: ['Quedan 2 liquidaciones sin pagar', 'otro']),
        paso('c', 'Arqueo'),
      ]);
      expect(motivoBloqueoCierre(e),
          'Aún no se puede cerrar: falta «Nómina». Quedan 2 liquidaciones sin pagar');
    });

    test('sin bloqueos usa el detalle del paso', () {
      final e = EstadoCierreMes(pref: '2026-12', cerradoEn: null, pasos: [
        paso('a', 'Respaldo', detalle: 'Falta exportar el respaldo'),
      ]);
      expect(motivoBloqueoCierre(e),
          'Aún no se puede cerrar: falta «Respaldo». Falta exportar el respaldo');
    });

    test('listo no tiene motivo', () {
      final e = EstadoCierreMes(pref: '2026-12', cerradoEn: null, pasos: [
        paso('a', 'Cola', verificado: true),
      ]);
      expect(motivoBloqueoCierre(e), '');
      expect(e.listo, isTrue);
    });
  });
}
