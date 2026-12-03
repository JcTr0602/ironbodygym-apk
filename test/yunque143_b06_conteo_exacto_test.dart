/// YUNQUE 1.42 → 1.43 · B-06: la tarjeta de Inicio decía
/// «100+ reportes» (la regla F2 de la época de una sola
/// página) pero el monto sumaba la lista COMPLETA ya
/// paginada por pendientes() (150 reportes): el conteo
/// estaba topado y el dinero no, en la misma frase, y la
/// señal de atención de Home contaba los 150 exactos.
///
/// Corrección: el conteo es el exacto de la lista, coherente
/// con el monto que la misma frase suma. La falsación del
/// carril B: foto de 150 pendientes de 1 000 → «150
/// reportes · 150 000 CUP por confirmar».
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/tarjeta_invitados_plus.dart';

ReportePlus _reporte(String id, double monto) => ReportePlus(
      id: id,
      invitadoId: 'inv-$id',
      nombre: 'Invitado $id',
      telefono: '58191577',
      monto: monto,
      referencia: 'REF$id',
      banco: 'BANDEC',
      movilOrigen: '58191577',
      creadoEn: DateTime(2026, 12, 1, 10),
    );

void main() {
  group('B-06 · conteo exacto coherente con el monto', () {
    test('150 pendientes: «150 reportes · 150.000 CUP»', () {
      final foto = FotoInvitadosInicio(
        pendientes: [for (var i = 0; i < 150; i++) _reporte('$i', 1000)],
      );
      expect(foto.reportes, 150);
      expect(foto.reportesTxt, '150',
          reason: 'sin tope «100+»: pendientes() ya pagina '
              'hasta agotar y la lista es el universo completo');
      expect(textoReportesPorConfirmar(foto),
          '150 reportes · 150.000 CUP por confirmar',
          reason: 'conteo y monto hablan del mismo universo');
    });

    test('100 pendientes exactos: «100», no «100+»', () {
      final foto = FotoInvitadosInicio(
        pendientes: [for (var i = 0; i < 100; i++) _reporte('$i', 1000)],
      );
      expect(foto.reportesTxt, '100');
      expect(textoReportesPorConfirmar(foto),
          '100 reportes · 100.000 CUP por confirmar');
    });

    test('pocos pendientes: la frase no cambia', () {
      final foto = FotoInvitadosInicio(
        pendientes: [_reporte('1', 1000), _reporte('2', 2000)],
      );
      expect(textoReportesPorConfirmar(foto),
          '2 reportes · 3.000 CUP por confirmar');
    });
  });
}
