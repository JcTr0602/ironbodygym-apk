/// Carril corr139-tienda · Nº81 (G4-04): la inscripción+venta
/// compuesta exige TAMBIÉN el permiso de inscribir — un
/// entrenador con permiso de vender suplementos pero SIN el
/// de inscribir no llega al diálogo de confirmación y no
/// encola la op (antes solo se comprobaba vender y la op
/// rebotaba al sincronizar con el stock ya descontado).
///
/// Patrón del arnés de la hermana YB-SER-01 (yunque_b_ser):
/// sin sesión, la foto de permisos vive en la caché de
/// usuario '' — aquí se siembra a medida: vender SÍ,
/// inscribir NO.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/ui/venta_suplemento_inscripcion.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('vender SÍ + inscribir NO: la compuesta se '
      'niega y no encola nada', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      await LocalDb.resetParaTest();
      await LocalDb.instance.db;
      // Foto de permisos a medida (usuario sin sesión: '@').
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'cache_permisos_entrenador_json@',
          jsonEncode({
            'can_cobrar_pagos': true,
            'can_inscribir_clientes': false,
            'can_editar_fichas': true,
            'can_gestionar_turnos': true,
            'can_registrar_gastos': true,
            'can_vender_suplementos': true,
            'can_view_payroll': true,
          }));
      await prefs.setBool('cache_entrenador_activo@', true);
      await prefs.setBool('cache_entrenador_habilitado@', true);
      PermisosEntrenador().limpiar();
      await PermisosEntrenador().cargar();
    });
    expect(PermisosEntrenador().canVenderSuplementos, isTrue);
    expect(PermisosEntrenador().canInscribirClientes, isFalse);

    await tester.pumpWidget(const MaterialApp(
      home: VentaSuplementoInscripcionScreen(
        suplemento: {
          'id': 5,
          'nombre': 'Proteína X',
          'stock': 10,
          'precio': 100,
        },
        cantidad: 1,
        precio: 100,
        moneda: 'CUP',
        precioOficial: 100,
      ),
    ));
    await tester.pump();
    await tester.enterText(
        find.byType(TextField).first, 'Cliente Nuevo');
    // 20×20 T2 · S04-120: «Revisar» nace bloqueado en
    // «Leyendo la mensualidad…» hasta que la lectura de
    // ajustes se asienta (E/S real FFI): se sondea su
    // llegada alternando zona real y bombas, como drenan
    // las jornadas la llegada de una fila.
    var listo = false;
    for (var i = 0; i < 40 && !listo; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 80));
      listo = find
          .text('Revisar la inscripción + venta')
          .evaluate()
          .isNotEmpty;
    }
    expect(listo, isTrue,
        reason: 'asentados los ajustes, el primario es '
            '«Revisar la inscripción + venta»');
    await tester.runAsync(() async {
      // F3B-13 (CONTRATO MOVIDO): el primario del
      // formulario es «Revisar la inscripción + venta» y
      // las guardas de permiso corren en ese toque, como
      // corrían en el de confirmar.
      await tester.tap(find.text('Revisar la inscripción + venta'));
      // Las guardas hacen E/S real (refresco de permisos).
      await Future<void>.delayed(
          const Duration(milliseconds: 500));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // La primera guarda (vender) pasa; la segunda (inscribir)
    // detiene el flujo: con el servidor del arnés muerto, el
    // aviso es el diálogo «Permisos sin comprobar» y nombra el
    // permiso de INSCRIBIR (no el de vender, que sí tiene).
    expect(find.text('Permisos sin comprobar'), findsOneWidget,
        reason: 'la guarda que detiene el flujo es la de '
            'inscribir');
    expect(
        find.textContaining('permiso para inscribir clientes'),
        findsOneWidget);
    await tester.tap(find.text('Entendido'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(Dialog), findsNothing,
        reason: 'aceptado el aviso, no queda diálogo de '
            'confirmación de la compuesta');
    expect(find.byType(VentaSuplementoInscripcionScreen),
        findsOneWidget,
        reason: 'la pantalla sigue abierta: no se inscribió');
    await tester.runAsync(() async {
      final db = await LocalDb.instance.db;
      final filas = await db.query('ops_queue');
      expect(filas, isEmpty,
          reason: 'sin permiso de inscribir no se encola la '
              'op compuesta');
    });
    expect(tester.takeException(), isNull);
  });
}
