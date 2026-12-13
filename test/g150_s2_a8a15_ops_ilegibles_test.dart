// 1.50 A8a-15: ops ilegibles fuera de todos los totales.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/servicios.dart';

Map<String, dynamic> _op(String payload) => {
      'op_uuid': 'u-$payload',
      'tipo': 'venta_servicio',
      'payload': payload,
      'creada_ts': '2026-12-13T08:00:00-04:00',
      'telegram_id': 1,
    };

void main() {
  test('payload ilegible: null estricto y conteo; vacío legítimo no', () {
    final mala = _op('{roto');
    final buena = _op('{"cantidad":2,"precio_unitario":100}');
    final vacia = _op('{}');
    expect(esPayloadOpIlegible(mala), isTrue);
    expect(payloadDeOpONull(mala), isNull);
    expect(esPayloadOpIlegible(buena), isFalse);
    expect(payloadDeOpONull(buena), isNotNull);
    expect(esPayloadOpIlegible(vacia), isFalse);
    expect(contarOpsIlegiblesServicios([mala, buena, vacia]), 1);
  });
  test('saldo de lote: la op ilegible no inventa unidades', () {
    final lote = {'id': 1, 'dosis_iniciales': 10, 'dosis_repuestas': 0};
    final mala = _op('{roto')
      ..['payload'] = '{"cantidad":3,"lote_id":1'; // JSON roto
    final saldo = saldoLoteDesde(
      lote: lote,
      ventasEspejo: const [],
      salidasEspejo: const [],
      opsPendientes: [mala],
    );
    expect(saldo, 10);
  });
  test('ventas de hoy desde cola: la ilegible no aparece como 1×0', () {
    final mala = _op('no-es-json');
    final out = ventasHoyDesdeCola(
      ops: [mala],
      uuidsEspejo: const {},
      fechaIso: '2026-12-13',
      nombresCliente: const {},
      personas: const {},
      tidSesion: 1,
    );
    expect(out, isEmpty);
  });
}
