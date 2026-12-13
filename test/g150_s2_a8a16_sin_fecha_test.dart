// 1.50 A8a-16: la op sin fecha no se imputa a «hoy».
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart';
import 'package:ironbody_gym/tiempo.dart';

void main() {
  test('ventas de hoy: sin fecha ni creada_ts queda fuera; con creada_ts entra',
      () {
    final hoy = hoyHabanaIso();
    Map<String, dynamic> op(Map<String, dynamic> extra) => {
          'op_uuid': 'u',
          'tipo': 'venta_servicio',
          'telegram_id': 1,
          ...extra,
        };
    final sinFecha = op({
      'payload': '{"cantidad":1,"precio_unitario":100,"cliente_id":1}',
    });
    final conCreada = op({
      'payload': '{"cantidad":1,"precio_unitario":100,"cliente_id":1}',
      'creada_ts': '${hoy}T08:00:00-04:00',
    });
    List<Map<String, dynamic>> run(Map<String, dynamic> o) =>
        ventasHoyDesdeCola(
          ops: [o],
          uuidsEspejo: const {},
          fechaIso: hoy,
          nombresCliente: const {},
          personas: const {},
          tidSesion: 1,
        );
    expect(run(sinFecha), isEmpty);
    expect(run(conCreada).length, 1);
    // El conteo de ops en cola tampoco la imputa a hoy.
    final c = contarOpsServiciosEnCola([sinFecha], desde: hoy, hasta: hoy);
    expect(c.total, 0);
  });
}
