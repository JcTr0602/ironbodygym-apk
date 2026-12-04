/// 1.44 (H-20): `estadoRemoto` de la fuente staff pide el
/// estado a la RENOVACIÓN de ESA release, no al manifiesto.
///
/// El manifiesto devuelve la oferta vigente para el
/// versionCode instalado — que puede ser otra release — y
/// con la lectura vieja una release retirada seguía
/// «activa» en la foto del manifiesto o su estado salía
/// desconocido mintiendo en la puerta de instalar. Con el
/// arreglo H-22 del servidor, la renovación responde por
/// la release pedida: borrador/pausada/revocada vuelven
/// ok:true con su estado y sin bloque de descarga.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/actualizacion_app.dart';
import 'package:ironbody_gym/actualizador_fuente.dart';

const _sha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

Map<String, dynamic> _manifiesto(String releaseId, String estado) => {
      'ok': true,
      'actualizacion': {
        'release_id': releaseId,
        'version': '1.44.0',
        'version_code': 106,
        'tamano_bytes': 1000,
        'sha256': _sha,
        'obligatoriedad': 'recomendada',
        'estado_release': estado,
      },
    };

void main() {
  test('estadoRemoto lee la renovación de ESA release, no el manifiesto',
      () async {
    final llamadas = <String>[];
    final fuente = FuenteActualizacionRemota(
      rpc: (nombre, params) async {
        llamadas.add(nombre);
        if (nombre == 'gestion_release_renovacion') {
          // La pedida fue REVOCADA tras su descubrimiento.
          return _manifiesto('rel-1', 'revocada');
        }
        // El manifiesto ofrecería OTRA release activa: con
        // la lectura vieja el estado de rel-1 salía
        // desconocido (o «activa» por la foto vieja).
        return _manifiesto('rel-2', 'activa');
      },
      haySesion: () async => true,
      proveedorVersionCodeInstalado: () async => 105,
    );
    expect(await fuente.estadoRemoto('rel-1'),
        EstadoReleaseRemoto.revocada);
    expect(llamadas, ['gestion_release_renovacion']);
  });

  test('estadoRemoto: renovación ok:false o de otra release = desconocido',
      () async {
    final fuenteFallo = FuenteActualizacionRemota(
      rpc: (nombre, params) async =>
          {'ok': false, 'motivo': 'fuera_de_cohorte'},
      haySesion: () async => true,
      proveedorVersionCodeInstalado: () async => 105,
    );
    expect(await fuenteFallo.estadoRemoto('rel-1'),
        EstadoReleaseRemoto.desconocido);
    final fuenteOtra = FuenteActualizacionRemota(
      rpc: (nombre, params) async => _manifiesto('rel-9', 'activa'),
      haySesion: () async => true,
      proveedorVersionCodeInstalado: () async => 105,
    );
    expect(await fuenteOtra.estadoRemoto('rel-1'),
        EstadoReleaseRemoto.desconocido);
  });

  test('estadoRemoto sin sesión no llama a la RPC', () async {
    var llamo = false;
    final fuente = FuenteActualizacionRemota(
      rpc: (nombre, params) async {
        llamo = true;
        return _manifiesto('rel-1', 'activa');
      },
      haySesion: () async => false,
      proveedorVersionCodeInstalado: () async => 105,
    );
    expect(await fuente.estadoRemoto('rel-1'),
        EstadoReleaseRemoto.desconocido);
    expect(llamo, isFalse);
  });
}
