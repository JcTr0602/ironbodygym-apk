// 1.50 A9a-16: timeout largo de escritura = resultado ambiguo.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';

void main() {
  test('el tope de escritura es largo (45–60 s) y distinto del de lectura',
      () {
    expect(
        InvitadosService.duracionTimeoutEscrituraRpc.inSeconds,
        inInclusiveRange(45, 60));
    expect(InvitadosService.duracionTimeoutEscrituraRpc,
        greaterThan(InvitadosService.duracionTimeoutLecturaRpc));
  });
  test('el error ambiguo se clasifica como transporte (opId se conserva)',
      () {
    // El mensaje de «resultado incierto» viaja como
    // InvitadoError RED genérico: esErrorTransporteInvitado
    // lo trata como transporte y el lote conserva su opId
    // para reconciliar contra el resultado cacheado.
    const e = InvitadoError('RED',
        'Sin respuesta del servidor: el resultado es incierto');
    expect(esErrorTransporteInvitado(e), isTrue);
  });
}
