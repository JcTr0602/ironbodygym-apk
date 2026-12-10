/// Gestión 1.39 · Carril G-A resto Zonas 6–7 (11 piezas:
/// G-A-48, 51, 54, 56, 58, 59, 60, 62, 63, 64, 65).
///
/// Patrón de la casa: lo funcional puro se prueba en
/// directo (G-A-65, G-A-60 con BD ffi propia); la lógica
/// privada de pantallas (filtros de audiencia, render de
/// plantillas, diálogos) se cubre con contratos de fuente,
/// como arg136_contratos / auditoria2_122, porque el
/// harness widget corre sin sesión de dueño y las lecturas
/// ffi no resuelven bajo FakeAsync (ver banco_widget_test).
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/comunidad_panel.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/visitas_invitados.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _fuente(String ruta) => File(ruta).readAsStringSync();

void main() {
  group('G-A-65 · bloques de la vitrina en el reporte', () {
    test('foto y cumple se nombran tras los demás bloques', () {
      final reportes = parseReportesComunidad(const {
        'ok': true,
        'reportes': [
          {
            'id': 3,
            'creado_en': '2026-11-20T10:00:00Z',
            'motivo': 'spam',
            'reportado': {
              'cliente_id': 42,
              'nick': 'AnaGym',
              'nombre_real': 'Ana Paz',
              'proyeccion': {
                'cliente_id': 42,
                'logros': {'lista': []},
                'foto': {'url': 'x'},
                'cumple': {'dia': 5, 'mes': 3},
              },
            },
            'reportante': {'cliente_id': 7, 'nombre_real': 'Luis'},
          },
        ],
      });
      expect(reportes!.length, 1);
      expect(reportes.single.bloquesProyeccion,
          ['Logros', 'Foto', 'Cumpleaños']);
    });

    test('sin foto ni cumple, la lista no los inventa', () {
      final reportes = parseReportesComunidad(const {
        'ok': true,
        'reportes': [
          {
            'id': 4,
            'creado_en': '2026-11-20T10:00:00Z',
            'motivo': 'spam',
            'reportado': {
              'cliente_id': 42,
              'nick': 'AnaGym',
              'nombre_real': 'Ana Paz',
              'proyeccion': {'cliente_id': 42, 'marcas': {}},
            },
            'reportante': {'cliente_id': 7, 'nombre_real': 'Luis'},
          },
        ],
      });
      expect(reportes!.single.bloquesProyeccion, ['Marcas']);
    });
  });

  group('G-A-60 · yaVisitoHoyInvitado (BD ffi)', () {
    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      LocalDb.nombreArchivoDbForzado =
          'test_gestion139_ga_resto_z67.db';
      final dir = await getDatabasesPath();
      final dbPath = p.join(dir, 'test_gestion139_ga_resto_z67.db');
      try {
        await File(dbPath).delete();
      } catch (_) {}
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
    });

    test('visita de ahora = hoy; de hace 3 días = no; '
        'clave vacía = no', () async {
      await LocalDb.instance.registrarVisitaInvitado(
        clave: 'tel:53112233',
        invitadoId: 'uuid-1',
        nombre: 'Invitado Hoy',
        tsIso: ahoraUtcReal().toIso8601String(),
      );
      await LocalDb.instance.registrarVisitaInvitado(
        clave: 'tel:53445566',
        invitadoId: 'uuid-2',
        nombre: 'Invitado Antiguo',
        tsIso: ahoraUtcReal()
            .subtract(const Duration(days: 3))
            .toIso8601String(),
      );
      expect(await yaVisitoHoyInvitado('tel:53112233'), isTrue);
      expect(await yaVisitoHoyInvitado('tel:53445566'), isFalse);
      expect(await yaVisitoHoyInvitado(''), isFalse);
      expect(await yaVisitoHoyInvitado('tel:00000000'), isFalse);
    });
  });

  group('G-A-54 · campañas sin cuentas de prueba', () {
    test('el conjunto de la casa es {238, 239, 241}', () {
      expect(kIdsClientesPrueba, {238, 239, 241});
    });

    test('ambas vías de audiencia excluyen por id (fuente)', () {
      final f = _fuente('lib/ui/campana_wa.dart');
      // Re-fijado (suite 1.39): G3-08 (oleada) reforzó la
      // exclusión — las dos ramas del switch ya no filtran
      // solo por id con kIdsClientesPrueba.contains, sino
      // por el predicado COMPLETO esClienteDePrueba (ids +
      // rangos de teléfono de banco 500000xx/510000xx), que
      // es también el que usa la vía RPC vía _esFilaPrueba.
      // El invariante G-A-54 se conserva y se amplía: las
      // cuentas de prueba nunca son audiencia, por ninguna
      // de las dos vías.
      expect(f.split('!esClienteDePrueba(').length - 1, 2);
      // Vía RPC: guarda previa a construir la fila.
      expect(f, contains('bool _esFilaPrueba'));
      expect(f, contains('!_esFilaPrueba(e)'));
      // El predicado completo vive en negocio.dart y sí
      // contiene el conjunto de ids de la casa.
      final n = _fuente('lib/negocio.dart');
      expect(n, contains('kIdsClientesPrueba.contains(id)'));
    });
  });

  group('contratos de fuente del resto de piezas', () {
    test('G-A-48 · reactivar + validación de ventana + '
        'quitar fecha', () {
      final f = _fuente('lib/ui/avisos_entrenador.dart');
      expect(f, contains('Future<void> _reactivar'));
      expect(f, contains("'Reactivar'"));
      expect(f,
          contains('La fecha «hasta» no puede ser anterior a «desde».'));
      expect(f, contains("tooltip: 'Quitar fecha'"));
    });

    test('G-A-51 · el permiso de bandeja pasa por _mutar', () {
      final f = _fuente('lib/ui/bandeja.dart');
      expect(f, contains('await _mutar('));
      expect(f, contains('() => cambiarPermisoBandeja(tid, v)'));
      // Ya no queda la llamada directa sin catch.
      expect(f, isNot(contains('await cambiarPermisoBandeja(tid, v);')));
    });

    test('G-A-56 · suelo en 0, notas y aviso de frescura', () {
      final f = _fuente('lib/ui/plantillas_mensaje.dart');
      expect(f, contains("diasVenc < 0 ? '0' : '\$diasVenc'"));
      expect(f, contains('{{folio_recibo}}: ese dato no viaja'));
      expect(f, contains('«días restantes» saldrá como 0.'));
      expect(f,
          contains('No se pudo comprobar la frescura de los datos'));
    });

    test('G-A-58 · otras categorías se pintan', () {
      final f = _fuente('lib/ui/gympedia.dart');
      expect(f, contains('_publicadosOtrasCategorias'));
      expect(f, contains("'Otras categorías'"));
      expect(f, contains('_filaPublicado(p)'));
    });

    test('G-A-59 · confirmación antes de publicar', () {
      final f = _fuente('lib/ui/editor_rutinas_gym.dart');
      expect(f, contains("'Fichas fuera de la Guía'"));
      expect(f, contains("aceptar: 'Publicar igual'"));
      expect(f, contains("cancelar: 'Volver'"));
    });

    test('G-A-62 · meta de la casa de constancia_real', () {
      final f = _fuente('lib/ui/panel_premios_catalogo.dart');
      expect(f, contains('_metaCasaConstanciaReal = 15'));
      expect(f, contains('Meta de la casa:'));
      expect(f, contains("logroId == 'constancia_real'"));
    });

    test('G-A-63 · chip de nivel con default seguro', () {
      final f = _fuente('lib/ui/gympedia.dart');
      expect(f, contains("esencial ? 'Esencial' : 'Plus'"));
      expect(f, contains('LocalDb.nivelGympediaDe(p)'));
    });

    test('G-A-64 · _porId sin cast duro', () {
      final f = _fuente('lib/ui/auditoria.dart');
      expect(f, isNot(contains("(c['id'] as int)")));
      expect(f, contains("int.tryParse('\${c['id'] ?? ''}')"));
    });
  });
}
