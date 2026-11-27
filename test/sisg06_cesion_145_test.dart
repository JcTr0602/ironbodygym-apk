/// 1.40 (ADJ-SISG-06) — cesión a 360×800 con escala de
/// texto 1,45 en las superficies de dinero y bandejas:
/// Nómina, Arqueo, Servicios, Suplementos, Por Decidir e
/// Incidencias. La regla: el botón baja o se abrevia
/// antes de comprimir el título o el importe; ningún
/// RenderFlex desborda. Las pantallas se montan con el
/// arnés de jornada de la casa (fuente Roboto cargada;
/// Barlow se mide en el banco con la fuente real, y su
/// métrica real es más estrecha que la de reserva de los
/// tests, así que el verde aquí es el suelo).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/arqueo.dart';
import 'package:ironbody_gym/ui/incidencias/lista_incidencias.dart';
import 'package:ironbody_gym/ui/nomina.dart';
import 'package:ironbody_gym/ui/por_decidir.dart';
import 'package:ironbody_gym/ui/servicios.dart';
import 'package:ironbody_gym/ui/suplementos.dart';

import 'jornada_ayudas.dart';

const _tidDueno = 735772141;
const _tidGabriel = 1403501391;
const _tidDuany = 969869611;

void _viewport145(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = 1.45;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Widget _host(Widget pantalla) => MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: pantalla,
    );

/// Drena y afirma que ningún error de layout recogido
/// es un desborde (la cesión de ADJ-SISG-06).
Future<void> _sinDesbordes(WidgetTester tester) async {
  await jornadaDrenar(tester, vueltas: 6);
  final errores = <String>[];
  var e = tester.takeException();
  while (e != null) {
    errores.add('$e');
    e = tester.takeException();
  }
  final desbordes =
      errores.where((x) => x.contains('overflowed')).toList();
  expect(desbordes, isEmpty,
      reason: 'ADJ-SISG-06: a 360×800 con escala 1,45 '
          'nadie desborda: $desbordes');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('SISG-06 · Nómina del dueño a 1,45: banda '
      'y tarjetas sin desborde', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('pagos', 401, {
        'id': 401,
        'cliente_id': 20,
        'fecha': hoyHabanaIso(),
        'monto': 2000,
        'metodo': 'efectivo',
        'telegram_user_id': _tidGabriel,
        'registrado_por': 'Gabriel',
      }, 1);
      await LocalDb.instance.upsertMirror('clientes', 20, {
        'id': 20,
        'nombre': 'Cliente De Prueba Con Nombre Largo',
        'estado': 'activo',
        'cuenta_casa': 0,
      }, 1);
    });
    _viewport145(tester);
    await tester.pumpWidget(_host(const NominaScreen()));
    await jornadaEsperar(tester, find.text('NETO TOTAL DEL MES'));
    await _sinDesbordes(tester);
  });

  testWidgets('SISG-06 · Arqueo a 1,45: banda del '
      'pendiente y filas sin desborde', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final hoy = hoyHabanaIso();
      await LocalDb.instance.upsertMirror('pagos', 301, {
        'id': 301,
        'cliente_id': 20,
        'fecha': hoy,
        'monto': 2000,
        'metodo': 'efectivo',
        'telegram_user_id': _tidGabriel,
        'registrado_por': 'Gabriel',
      }, 1);
      await LocalDb.instance.upsertMirror('pagos', 302, {
        'id': 302,
        'cliente_id': 21,
        'fecha': hoy,
        'monto': 900,
        'metodo': 'efectivo',
        'telegram_user_id': _tidGabriel,
        'registrado_por': 'Gabriel',
      }, 1);
    });
    _viewport145(tester);
    await tester.pumpWidget(_host(const ArqueoScreen()));
    await jornadaEsperar(tester, find.text('PENDIENTE POR LIQUIDAR'));
    await _sinDesbordes(tester);
  });

  testWidgets('SISG-06 · Servicios a 1,45: la fila de '
      'venta abrevia y no desborda; suelo de 48 dp',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      final ahora = ahoraHabana();
      for (final tid in [_tidGabriel, _tidDueno]) {
        await db.insert('turnos', {
          'turno_id': 'turno-sisg06-$tid',
          'fecha_turno': hoyHabanaIso(),
          'turno': ahora.hour >= 12 ? 'tarde' : 'mañana',
          'hora_apertura': isoHabana(ahora),
          'hora_cierre': null,
          'telegram_id': tid,
          'estado': 'abierto_local',
          'cubre_a': null,
        });
      }
      await LocalDb.instance.upsertMirror('suplementos', 5, {
        'id': 5,
        'nombre': 'Pre-entreno Jornada',
        'precio': 2500,
        'stock': 4,
      }, 1);
      await LocalDb.instance.upsertMirror('servicio_pomos', 7, {
        'id': 7,
        'activo': 1,
        'titular_telegram_id': _tidGabriel,
        'es_principal': 0,
        'dosis_asignadas': 10,
        'dosis_repartidas': 0,
        'suplemento_id': 5,
      }, 1);
      await LocalDb.instance.upsertMirror('servicio_pomos', 8, {
        'id': 8,
        'activo': 1,
        'titular_telegram_id': _tidDueno,
        'es_principal': 1,
        'dosis_asignadas': 20,
        'dosis_repartidas': 0,
        'suplemento_id': 5,
      }, 1);
      await LocalDb.instance
          .upsertMirror('servicio_agua_movimientos', 1, {
        'id': 1,
        'tipo': 'entrada',
        'cantidad': 10,
        'costo_unitario': 100,
      }, 1);
      await LocalDb.instance.setAjustes({'servicio_precio_agua': 300});
      await LocalDb.instance.setMeta(
          'usuarios_apk',
          jsonEncode([
            {'telegram_id': _tidGabriel, 'nombre': 'Gabriel'},
            {'telegram_id': _tidDuany, 'nombre': 'Duany'},
            {'telegram_id': _tidDueno, 'nombre': 'Jc'},
          ]));
    });
    _viewport145(tester);
    await tester.pumpWidget(_host(const ServiciosScreen()));
    await jornadaEsperar(tester, find.text('Dosis'));
    // Con escala 1,45 manda la etiqueta corta (SISG-05).
    expect(find.text('Dosis+agua'), findsOneWidget,
        reason: 'a escala >1,25 la acción de venta usa '
            'su etiqueta corta');
    final boton = find.widgetWithText(FilledButton, 'Dosis');
    expect(boton, findsOneWidget);
    expect(tester.getSize(boton).height, greaterThanOrEqualTo(48),
        reason: 'ADJ-SISG-05: suelo táctil de 48 dp sin '
            'densidad compacta');
    await _sinDesbordes(tester);
  });

  testWidgets('SISG-06 · Suplementos a 1,45: catálogo '
      'sin desborde', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('suplementos', 5, {
        'id': 5,
        'nombre': 'Proteína de suero sabor chocolate con '
            'nombre comercial muy largo',
        'precio': 9500,
        'stock': 7,
      }, 1);
      await LocalDb.instance.upsertMirror('suplementos', 6, {
        'id': 6,
        'nombre': 'Creatina',
        'precio': 4500,
        'stock': 0,
      }, 1);
    });
    _viewport145(tester);
    await tester.pumpWidget(_host(const SuplementosScreen()));
    await jornadaDrenar(tester, vueltas: 6);
    await _sinDesbordes(tester);
  });

  testWidgets('SISG-06 · Por Decidir a 1,45: filas de '
      'la bandeja sin desborde', (tester) async {
    await jornadaPreparar(tester);
    _viewport145(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: Scaffold(
        body: SingleChildScrollView(
          child: BandejaPorDecidir(
            incidencias: 2,
            onIr: (_) {},
            cargarRemotas: () async =>
                const ConteosRemotosPorDecidir(
                    vales: 1, plus: 1, comunidad: 1),
            cargarCongelaciones: () async =>
                (ok: true, pendientes: 1),
            cargarArqueos: () async => [
              {
                'telegram_id': _tidGabriel,
                'nombre': 'Gabriel',
                'cup': 2900.0,
                'usd': 0.0,
              },
            ],
            cargarCatalogo: () async => 1,
          ),
        ),
      ),
    ));
    await _sinDesbordes(tester);
  });

  testWidgets('SISG-06 · Incidencias a 1,45: botones '
      'resumen, tarjeta y hojas sin desborde',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      await d.insert('incidencias_local', {
        'id': 'inc-sisg06',
        'tipo_id': null,
        'descripcion': 'La máquina de extensión de '
            'cuádriceps hace un ruido raro al subir',
        'detalle': null,
        'estado': 'pendiente',
        'asignado_a': null,
        'prioridad': 'alta',
        'fecha_limite': null,
        'ubicacion': 'Zona de piernas',
        'creada_por': 'Duany',
        'creada_en': null,
        'resuelta_por': null,
        'resuelta_en': null,
        'nota_resolucion': null,
        'version': 1,
        'sync_estado': 'synced',
        'actualizado_en': null,
      });
    });
    _viewport145(tester);
    await tester
        .pumpWidget(_host(const ListaIncidenciasScreen()));
    await jornadaEsperar(tester, find.text('Estado: Todas'));
    await _sinDesbordes(tester);
    // La hoja de Estado a 1,45.
    await tester.tap(find.text('Estado: Todas'));
    await jornadaDrenar(tester, vueltas: 4);
    await _sinDesbordes(tester);
    await tester.tap(find.text('Pendientes').last);
    await jornadaDrenar(tester, vueltas: 4);
    expect(find.text('Estado: Pendientes'), findsOneWidget,
        reason: 'ADJ-SISG-03: el botón resume el estado '
            'elegido en la hoja');
    // La hoja de Filtros a 1,45.
    await tester.tap(find.text('Filtros'));
    await jornadaDrenar(tester, vueltas: 4);
    await _sinDesbordes(tester);
  });
}
