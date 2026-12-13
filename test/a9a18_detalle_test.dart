import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';

void main() {
  test('A9a-18: detalle con id distinto del pedido se rechaza', () async {
    final svc = InvitadosService(rpc: (nombre, params) async {
      return <String, dynamic>{'id': 'otro-id', 'nombre': 'Fantasma'};
    });
    await expectLater(
      svc.detalle('id-pedido'),
      throwsA(isA<InvitadoError>()),
    );
  });
  test('A9a-18: detalle con id vacío se rechaza', () async {
    final svc = InvitadosService(rpc: (nombre, params) async {
      return <String, dynamic>{'nombre': 'Sin id'};
    });
    await expectLater(
      svc.detalle('id-pedido'),
      throwsA(isA<InvitadoError>()),
    );
  });
}
