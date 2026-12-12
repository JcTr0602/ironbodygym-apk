// 1.50 A8a-14: una fila espejo stringificada no tumba
// historial/totales/ranking; horaVentaServicio no revienta
// con fechas de longitud 12-15.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart';

void main() {
  test('horaVentaServicio: fecha de 13 caracteres no lanza', () {
    expect(horaVentaServicio({'fecha': '2026-12-12 1'}), '—');
    expect(horaVentaServicio({'fecha': '2026-12-12'}), '—');
    expect(
        horaVentaServicio({'fecha': '2026-12-12 08:30:00'}), '08:30');
    expect(horaVentaServicio({'hora': '09:15'}), '09:15');
  });

  test('entradas con id/monto/cantidad como texto no lanzan', () {
    final entradas = entradasHistorialServicios(
      ventas: [
        {
          'id': '7',
          'fecha': '2026-12-12',
          'tipo': 'dosis_sin_agua',
          'cantidad': '2',
          'precio_unitario': '300',
          'cliente_nombre': 'Ana',
          'metodo': 'efectivo',
        },
        {
          'id': '3',
          'fecha': '2026-12-12',
          'tipo': 'agua_suelta',
          'cantidad': 1,
          'precio_unitario': 100,
          'cliente_nombre': 'Luis',
          'metodo': 'efectivo',
        },
      ],
      salidas: [
        {'id': '9', 'fecha': '2026-12-12', 'dosis': '1'},
      ],
      reversadas: const {},
    );
    expect(entradas.length, 3);
    // Ordenadas por id descendente dentro del mismo día.
    expect(entradas.first['id'], 9);
    final t = totalesDiaHistorialServicios(entradas);
    expect(t.importe, 700.0);
  });

  test('ranking con cantidad/precio como texto no lanza', () {
    final r = rankingServicios([
      {
        'cliente_id': '5',
        'cliente_nombre': 'Ana',
        'cantidad': '2',
        'precio_unitario': '250',
        'tipo': 'dosis_sin_agua',
        'fecha': '2026-12-12',
      },
    ]);
    expect(r.length, 1);
    expect(r.first['monto'], 500.0);
    expect(r.first['unidades'], 2);
  });
}
