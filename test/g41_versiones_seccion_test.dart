// G41-VERSIONES: la sección «Actualizaciones de
// Clientes» del panel «Versiones de las apps» con las
// costuras de las RPC inyectadas (sin red ni BD): la
// release real de la 1.0 en borrador se ve y se gobierna
// sin tocar el servidor.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/ui/versiones_apps.dart';

AccesoCliente _cliente(int id, String? version) => AccesoCliente(
      clienteId: id,
      nombre: 'Cliente $id',
      telefono: '5800000$id',
      activo: true,
      intentosFallidos: 0,
      bloqueadoHasta: null,
      estaBloqueado: false,
      ultimoAccesoEn: null,
      createdAt: null,
      ultimaAppVersion: version,
    );

Map<String, dynamic> _release({
  String estado = 'borrador',
  int cohort = 0,
}) =>
    {
      'id': '9ac4c84c-ed32-4835-ae4a-ae629db2cabc',
      'app': 'clientes',
      'version_name': '1.0.0',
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

Widget _envolver(_DobleRpc doble, {List<AccesoCliente>? flota}) =>
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SeccionReleasesActualizador(
            cargarReleases: doble.cargar,
            ejecutarAccion: doble.actuar,
            flota: flota,
          ),
        ),
      ),
    );

void main() {
  group('SeccionReleasesActualizador', () {
    testWidgets('la 1.0 en borrador se ve con su única acción',
        (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release()],
        },
      ]);
      await t.pumpWidget(_envolver(doble));
      await t.pumpAndSettle();
      expect(find.text('Actualizaciones de Clientes'), findsOneWidget);
      expect(find.text('Clientes 1.0.0'), findsOneWidget);
      expect(find.text('En borrador'), findsOneWidget);
      expect(find.textContaining('código 42'), findsOneWidget);
      expect(find.textContaining('123,8 MB'), findsOneWidget);
      expect(find.text('Activar fase…'), findsOneWidget);
      expect(find.text('Pausar'), findsNothing);
      expect(find.text('Revocar'), findsNothing);
    });

    testWidgets('sin releases: una línea honesta, sin huecos',
        (t) async {
      final doble = _DobleRpc([
        {'ok': true, 'releases': <dynamic>[]},
      ]);
      await t.pumpWidget(_envolver(doble));
      await t.pumpAndSettle();
      expect(find.textContaining('Aún no hay actualizaciones'),
          findsOneWidget);
    });

    testWidgets('un error del servidor se traduce, no se escupe',
        (t) async {
      final doble = _DobleRpc([
        {'ok': false, 'error': 'SOLO_DUENO'},
      ]);
      await t.pumpWidget(_envolver(doble));
      await t.pumpAndSettle();
      expect(find.textContaining('Solo la cuenta del dueño'),
          findsOneWidget);
      expect(find.textContaining('SOLO_DUENO'), findsNothing);
      expect(find.text('Reintentar'), findsOneWidget);
    });

    testWidgets(
        'activar al 25 %: el diálogo estima antes de confirmar '
        'y la acción viaja con su cohorte', (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release()],
        },
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 25)],
        },
      ]);
      final flota = [
        _cliente(1, '0.12.0'),
        _cliente(2, '0.12.0'),
        _cliente(3, '0.12.0'),
        _cliente(4, '0.12.0'),
        _cliente(5, '1.0.0'),
      ];
      await t.pumpWidget(_envolver(doble, flota: flota));
      await t.pumpAndSettle();
      await t.tap(find.text('Activar fase…'));
      await t.pumpAndSettle();
      // La estimación con la fase inicial (5 %) y tras
      // elegir el 25 %: 4 elegibles → ≈1.
      expect(find.textContaining('están por debajo de la 1.0.0'),
          findsOneWidget);
      await t.tap(find.text('25 %'));
      await t.pumpAndSettle();
      expect(find.textContaining('recibirían ≈1'), findsOneWidget);
      await t.tap(find.text('Activar fase'));
      await t.pumpAndSettle();
      expect(doble.acciones, [
        {
          'p_id': '9ac4c84c-ed32-4835-ae4a-ae629db2cabc',
          'p_accion': 'activar',
          'p_cohort_percent': 25,
        },
      ]);
      expect(find.textContaining('quedó activa en la fase del 25 %'),
          findsOneWidget);
      expect(find.text('Activa · fase 25 %'), findsOneWidget);
    });

    testWidgets('pausar pide confirmación y viaja sin cohorte',
        (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 25)],
        },
        {
          'ok': true,
          'releases': [_release(estado: 'pausada', cohort: 25)],
        },
      ]);
      await t.pumpWidget(_envolver(doble));
      await t.pumpAndSettle();
      await t.tap(find.text('Pausar'));
      await t.pumpAndSettle();
      expect(find.textContaining('no se ofrecen descargas nuevas'),
          findsWidgets);
      await t.tap(find.text('Pausar').last);
      await t.pumpAndSettle();
      expect(doble.acciones, [
        {
          'p_id': '9ac4c84c-ed32-4835-ae4a-ae629db2cabc',
          'p_accion': 'pausar',
          'p_cohort_percent': null,
        },
      ]);
      expect(find.text('Pausada · fase 25 %'), findsOneWidget);
    });

    testWidgets('revocar exige deslizar y la revocada no '
        'ofrece acciones', (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 25)],
        },
        {
          'ok': true,
          'releases': [_release(estado: 'revocada', cohort: 25)],
        },
      ]);
      await t.pumpWidget(_envolver(doble));
      await t.pumpAndSettle();
      await t.tap(find.text('Revocar'));
      await t.pumpAndSettle();
      expect(find.text('Desliza para revocar'), findsOneWidget);
      expect(doble.acciones, isEmpty);
      await t.timedDrag(
        find.byKey(const ValueKey('deslizar-pulgar')),
        const Offset(500, 0),
        const Duration(milliseconds: 600),
      );
      await t.pumpAndSettle();
      expect(doble.acciones, [
        {
          'p_id': '9ac4c84c-ed32-4835-ae4a-ae629db2cabc',
          'p_accion': 'revocar',
          'p_cohort_percent': null,
        },
      ]);
      expect(find.text('Revocada'), findsOneWidget);
      expect(find.text('Activar fase…'), findsNothing);
      expect(find.text('Reanudar fase…'), findsNothing);
    });
  });
}
