/// Cazadores de las correcciones del pase Neon N141-05
/// (panel de releases del actualizador), según ADJ_N141-05:
/// - -03: las fechas se formatean en hora de La Habana,
///   no en UTC crudo.
/// - -02: el fallo de la recarga tras una acción SE VE
///   aunque ya haya lista pintada, y los botones quedan
///   bloqueados hasta que la recarga termina.
/// - -04: la sección solo gobierna releases de la app
///   'clientes'; una activa de otra app no se lista ni
///   provoca el aviso «quedará pausada».
/// - -05: sin «Subir fase» al 100 %; el diálogo solo
///   ofrece fases estrictamente mayores que la vigente
///   y una cohorte no estándar nunca se rebaja en
///   silencio.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/ui/versiones_apps.dart';
import 'package:ironbody_gym/versiones_releases.dart';

Map<String, dynamic> _release({
  String id = '9ac4c84c-ed32-4835-ae4a-ae629db2cabc',
  String app = 'clientes',
  String version = '1.0.0',
  String estado = 'borrador',
  int cohort = 0,
}) =>
    {
      'id': id,
      'app': app,
      'version_name': version,
      'version_code': 42,
      'package_name': 'com.ironbodygym.ironbody_clientes',
      'estado': estado,
      'cohort_percent': cohort,
      'size_bytes': 129863987,
      'notes': null,
      'created_at': '2026-11-30T20:50:52.765046+00:00',
      'activated_at': null,
      'paused_at': null,
      'revoked_at': null,
      'created_by': 'pipeline-r2-10',
      'activated_by': null,
    };

/// Doble de las RPC: [respuestas] se consume en orden en
/// cada carga; las acciones quedan registradas.
class _DobleRpc {
  final List<Map<String, dynamic>> respuestas;
  var cargas = 0;
  final acciones = <Map<String, dynamic>>[];
  Map<String, dynamic> respuestaAccion = {'ok': true};

  _DobleRpc(this.respuestas);

  Future<Map<String, dynamic>> cargar() async =>
      respuestas[(cargas++).clamp(0, respuestas.length - 1)];

  Future<Map<String, dynamic>> actuar(
      Map<String, dynamic> payload) async {
    acciones.add(payload);
    return respuestaAccion;
  }
}

Widget _envolver({
  required Future<Map<String, dynamic>> Function() cargar,
  required Future<Map<String, dynamic>> Function(
          Map<String, dynamic>)
      actuar,
  List<AccesoCliente>? flota,
}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SeccionReleasesActualizador(
            cargarReleases: cargar,
            ejecutarAccion: actuar,
            flota: flota,
          ),
        ),
      ),
    );

void main() {
  group('N141-05-03 · fechas en hora de La Habana', () {
    test('un instante UTC de la noche habanera cae en SU día', () {
      // 2026-12-02T01:00Z = 1-dic 20:00 en La Habana:
      // en UTC crudo salía «02/12/2026».
      expect(
        formatoFechaRelease(DateTime.parse('2026-12-02T01:00:00+00:00')),
        '01/12/2026',
      );
      // Control sin falso positivo: el mediodía UTC es el
      // mismo día en ambas zonas.
      expect(
        formatoFechaRelease(DateTime.parse('2026-12-02T12:00:00+00:00')),
        '02/12/2026',
      );
    });
  });
}
