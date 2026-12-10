/// P-GES-87 (Gestión 1.48): el método de un adelanto aprobado
/// QUEDA REGISTRADO — la fila resuelta lo lee del espejo
/// (`metodo_resolucion`) y la decisión aún en cola lo enseña
/// desde el payload de su op (método+destino).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';

void main() {
  group('P-GES-87 · método registrado en la fila resuelta', () {
    test('fromMirror lee metodo_resolucion y su etiqueta', () {
      final s = SolicitudAdelanto.fromMirror({
        'id': 5,
        'monto': 1000,
        'motivo': 'x',
        'estado': 'aprobado',
        'destino_resolucion': 'pendiente',
        'metodo_resolucion': 'efectivo',
      });
      expect(s.metodoEtiqueta, 'Efectivo');
      expect(s.destinoEtiqueta, 'Pendiente a entregar');
    });

    test('sin dato de método no se inventa etiqueta', () {
      final s = SolicitudAdelanto.fromMirror({
        'id': 6,
        'monto': 500,
        'motivo': 'x',
        'estado': 'aprobado',
      });
      expect(s.metodoEtiqueta, isNull);
      expect(s.metodoResolucion, isNull);
    });
  });

  group('P-GES-87 · la decisión encolada enseña método+destino', () {
    test('el overlay extrae metodo y destino del payload de la op', () {
      final base = SolicitudAdelanto.fromMirror({
        'id': 9,
        'monto': 2000,
        'motivo': 'x',
        'estado': 'pendiente',
      });
      final out = solicitudesConResoluciones(
        espejo: [base],
        opsResolucion: [
          {
            'tipo': kTipoOpResolverSolicitudAdelanto,
            'estado': 'pendiente',
            'payload': jsonEncode({
              'solicitud_id': '9',
              'decision': 'aprobado',
              'destino': 'nomina',
              'metodo': 'transferencia',
            }),
          },
        ],
      );
      expect(out.single.estadoOpResolucion, 'encolada');
      expect(out.single.metodoOpEtiqueta, 'Transferencia');
      expect(out.single.destinoOpEtiqueta, 'Nómina');
    });
  });
}
