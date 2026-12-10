/// F2F-01 · Actividad: un solo día manda (ADJ_F2_A6 102-02/102-03).
library;
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/actividad.dart';

void main() {
  final ahora = DateTime(2026, 11, 11, 22, 0);
  test('agrupar usa el día del hecho (captura), no el de subida', () {
    final g = agruparActividadPorDia([
      {'ts': '2026-11-11 09:00:00', 'captura_ts': '2026-11-10 20:00:00'},
    ], ahora);
    expect(g.single.key, 'Ayer');
  });
  test('diferencia de 3 min: las dos horas, etiquetadas', () {
    expect(
      horasSubtituloActividad({
        'ts': '2026-11-11 09:15:00',
        'captura_ts': '2026-11-11 09:12:00',
      }, ahora),
      'Hecho 09:12 · Subido 09:15',
    );
  });
  test('mismo minuto: una sola hora', () {
    expect(
      horasSubtituloActividad({
        'ts': '2026-11-11 09:12:30',
        'captura_ts': '2026-11-11 09:12:00',
      }, ahora),
      '09:12',
    );
  });
}
