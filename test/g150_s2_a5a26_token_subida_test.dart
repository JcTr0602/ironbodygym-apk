// 1.50 A5a-26: token de cancelación de la subida de foto.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sync.dart';

void main() {
  test('token: nace sin cancelar y cancelar es pegajoso', () {
    final t = TokenCancelacionSubidaFoto();
    expect(t.cancelado, isFalse);
    t.cancelar();
    expect(t.cancelado, isTrue);
  });
  test('subirFotoCola con token ya cancelado no sube nada', () async {
    final t = TokenCancelacionSubidaFoto()..cancelar();
    final res = await SyncEngine.instance.subirFotoCola(
      opUuid: 'a5a26',
      tipo: 'comp',
      objectPath: 'x/y.webp',
      bytes: Uint8List.fromList([1, 2, 3]),
      claveTusLoc: 'tus_loc_a5a26',
      claveTusOffset: 'tus_offset_a5a26',
      tokenCancelacion: t,
    );
    expect(res.estado, EstadoSubida.reintentable);
    expect(res.error, contains('cancelada'));
  });
}
