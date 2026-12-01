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

  group('N141-05-02 · la recarga fallida se ve y _actuando '
      'aguanta hasta la recarga', () {
    testWidgets('acción con éxito + recarga que falla: la '
        'lista vieja se queda, pero avisada', (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release()],
        },
        {'ok': false, 'error': 'SOLO_DUENO'},
      ]);
      await t.pumpWidget(_envolver(
          cargar: doble.cargar, actuar: doble.actuar));
      await t.pumpAndSettle();
      await t.tap(find.text('Activar fase…'));
      await t.pumpAndSettle();
      await t.tap(find.text('Activar fase'));
      await t.pumpAndSettle();
      // La acción SÍ ocurrió en el servidor (el mensaje lo
      // dice) y la recarga falló: la tarjeta vieja sigue…
      expect(find.textContaining('quedó activa en la fase '
          'del 5 %'), findsOneWidget);
      expect(find.text('Clientes 1.0.0'), findsOneWidget);
      expect(find.text('En borrador'), findsOneWidget);
      // …pero el fallo de la recarga SE VE sobre la lista.
      expect(
        find.textContaining('No se pudo actualizar la '
            'lista; lo que ves puede estar viejo'),
        findsOneWidget,
      );
    });

    testWidgets('los botones del estado viejo quedan '
        'bloqueados mientras la recarga está en vuelo',
        (t) async {
      var cargas = 0;
      final recarga = Completer<Map<String, dynamic>>();
      Future<Map<String, dynamic>> cargar() {
        cargas++;
        if (cargas == 1) {
          return Future.value({
            'ok': true,
            'releases': [_release()],
          });
        }
        return recarga.future;
      }

      await t.pumpWidget(_envolver(
        cargar: cargar,
        actuar: (p) async => {'ok': true},
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('Activar fase…'));
      await t.pumpAndSettle();
      await t.tap(find.text('Activar fase'));
      await t.pump();
      await t.pump();
      // La acción ya respondió pero la recarga sigue en
      // vuelo: el botón de la tarjeta vieja NO es
      // interactivo (antes _actuando ya se había liberado).
      final boton = t.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Activar fase…'));
      expect(boton.onPressed, isNull,
          reason: '_actuando solo se libera tras la recarga');
      recarga.complete({
        'ok': true,
        'releases': [_release(estado: 'activa', cohort: 5)],
      });
      await t.pumpAndSettle();
      expect(find.text('Activa · fase 5 %'), findsOneWidget);
    });
  });

  group('N141-05-04 · la sección solo gobierna Clientes', () {
    testWidgets('una release de otra app no se lista ni '
        'provoca el aviso «quedará pausada»', (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [
            _release(
              id: 'aaaaaaa1-0000-0000-0000-000000000001',
              app: 'gestion',
              version: '9.9.9',
              estado: 'activa',
              cohort: 50,
            ),
            _release(),
          ],
        },
      ]);
      await t.pumpWidget(_envolver(
          cargar: doble.cargar, actuar: doble.actuar));
      await t.pumpAndSettle();
      // La fila ajena no aparece (sin el filtro saldría
      // rotulada «Clientes 9.9.9», que es otra app).
      expect(find.text('Clientes 9.9.9'), findsNothing);
      expect(find.text('Clientes 1.0.0'), findsOneWidget);
      // Y activar la de Clientes no anuncia la pausa de
      // una activa que el servidor no pausaría (es de
      // otra app).
      await t.tap(find.text('Activar fase…'));
      await t.pumpAndSettle();
      expect(find.textContaining('quedará pausada'), findsNothing);
    });
  });

  group('N141-05-05 · sin «Subir fase» al 100 % y sin '
      'bajar la cohorte', () {
    test('accionesDeRelease: la activa al 100 % no '
        'ofrece activar', () {
      expect(accionesDeRelease('activa', cohortPercent: 100),
          [AccionRelease.pausar, AccionRelease.revocar]);
      expect(accionesDeRelease('activa', cohortPercent: 25),
          contains(AccionRelease.activar));
    });

    testWidgets('activa al 100 %: no hay botón «Subir '
        'fase…»', (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 100)],
        },
      ]);
      await t.pumpWidget(_envolver(
          cargar: doble.cargar, actuar: doble.actuar));
      await t.pumpAndSettle();
      expect(find.text('Activa · fase 100 %'), findsOneWidget);
      expect(find.text('Subir fase…'), findsNothing);
      expect(find.text('Pausar'), findsOneWidget);
      expect(find.text('Revocar'), findsOneWidget);
    });

    testWidgets('activa al 50 %: el diálogo solo ofrece '
        'fases mayores', (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 50)],
        },
      ]);
      await t.pumpWidget(_envolver(
          cargar: doble.cargar, actuar: doble.actuar));
      await t.pumpAndSettle();
      await t.tap(find.text('Subir fase…'));
      await t.pumpAndSettle();
      expect(find.textContaining('Fase actual: 50 %'),
          findsOneWidget);
      expect(find.text('5 %'), findsNothing);
      expect(find.text('25 %'), findsNothing);
      expect(find.text('50 %'), findsNothing);
      expect(find.text('100 %'), findsOneWidget);
    });

    testWidgets('activa al 25 %: confirmar sin tocar '
        'chips sube a la menor fase mayor (50), no '
        'repite la vigente', (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 25)],
        },
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 50)],
        },
      ]);
      await t.pumpWidget(_envolver(
          cargar: doble.cargar, actuar: doble.actuar));
      await t.pumpAndSettle();
      await t.tap(find.text('Subir fase…'));
      await t.pumpAndSettle();
      await t.tap(find.text('Activar fase'));
      await t.pumpAndSettle();
      expect(doble.acciones, [
        {
          'p_id': '9ac4c84c-ed32-4835-ae4a-ae629db2cabc',
          'p_accion': 'activar',
          'p_cohort_percent': 50,
        },
      ]);
    });

    testWidgets('cohorte no estándar (10 %): se muestra '
        'como actual y jamás se rebaja a 5 en silencio',
        (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 10)],
        },
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 25)],
        },
      ]);
      await t.pumpWidget(_envolver(
          cargar: doble.cargar, actuar: doble.actuar));
      await t.pumpAndSettle();
      await t.tap(find.text('Subir fase…'));
      await t.pumpAndSettle();
      expect(find.textContaining('Fase actual: 10 %'),
          findsOneWidget);
      expect(find.text('5 %'), findsNothing);
      await t.tap(find.text('Activar fase'));
      await t.pumpAndSettle();
      // Sin tocar chips manda la menor fase mayor: 25.
      expect(doble.acciones.single['p_cohort_percent'], 25);
    });

    testWidgets('pausada al 25 %: reanudar en su misma '
        'fase sigue posible (los chips solo suben)',
        (t) async {
      final doble = _DobleRpc([
        {
          'ok': true,
          'releases': [_release(estado: 'pausada', cohort: 25)],
        },
        {
          'ok': true,
          'releases': [_release(estado: 'activa', cohort: 25)],
        },
      ]);
      await t.pumpWidget(_envolver(
          cargar: doble.cargar, actuar: doble.actuar));
      await t.pumpAndSettle();
      await t.tap(find.text('Reanudar fase…'));
      await t.pumpAndSettle();
      expect(find.textContaining('Fase actual: 25 %'),
          findsOneWidget);
      expect(find.text('5 %'), findsNothing);
      await t.tap(find.text('Activar fase'));
      await t.pumpAndSettle();
      expect(doble.acciones.single['p_cohort_percent'], 25);
      expect(find.text('Activa · fase 25 %'), findsOneWidget);
    });
  });
}
