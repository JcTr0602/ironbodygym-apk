// 1.50 (A4A-26): verificar un archivo que no se puede
// leer devuelve fallo `ilegible`, no lanza.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_verificacion.dart';

class _PuertoNulo implements PuertoInfoApk {
  @override
  Future<InfoApk?> infoApk(String ruta) async => null;
  @override
  Future<InfoApk?> infoInstalada() async => null;
}

void main() {
  test('A4A-26 · archivo inexistente → fallo ilegible sin lanzar',
      () async {
    final v = VerificadorActualizacion(puerto: _PuertoNulo());
    final oferta = OfertaActualizacion(
      releaseId: 'r1',
      versionCode: 2,
      tamanoBytes: 10,
      sha256: 'a' * 64,
    );
    final r = await v.verificar(
      archivo: File('/no/existe/este/archivo.apk'),
      oferta: oferta,
      versionCodeInstalado: 1,
    );
    expect(r.ok, isFalse);
    expect(r.fallo, FalloVerificacion.ilegible);
  });
}
