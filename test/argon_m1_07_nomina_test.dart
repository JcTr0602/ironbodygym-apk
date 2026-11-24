/// 1.39 (Argón M1-07): la celda «Mi base del mes
/// (×tarifa)» de la tarjeta del entrenador enseñaba la
/// base (pagaron × tarifa) y navegaba a la nómina SIN
/// compuerta, mientras el pie «Mi nómina» de la misma
/// tarjeta sí exigía can_view_payroll: la misma
/// información con dos reglas distintas, y la celda era
/// la puerta sin llave. La corrección la gobierna con
/// el mismo permiso: sin la llave, la celda no se pinta
/// (y «Pagaron el mes» queda a ancho completo).
///
/// Arnés de Jornada (FFI NoIsolate: la carga aterriza y
/// la tarjeta se pinta de verdad). El sembrado de
/// permisos de la casa trae can_view_payroll: true; el
/// caso cazador lo re-siembra en false para la sesión
/// de Gabriel y recarga el singleton.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'jornada_ayudas.dart';

Future<void> _sembrarSinNomina(WidgetTester tester) async {
  await tester.runAsync(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'cache_permisos_entrenador_json@gabriel',
        jsonEncode({
          'can_cobrar_pagos': true,
          'can_inscribir_clientes': true,
          'can_editar_fichas': true,
          'can_gestionar_turnos': true,
          'can_registrar_gastos': true,
          'can_vender_suplementos': true,
          'can_view_payroll': false,
        }));
    PermisosEntrenador().limpiar();
    await PermisosEntrenador().cargar();
  });
  expect(PermisosEntrenador().canViewPayroll, isFalse,
      reason: 'la foto sin nómina quedó cargada');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
  });

  testWidgets(
      'M1-07: sin can_view_payroll, la celda «Mi base '
      'del mes» no se pinta; «Pagaron el mes» sí',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await _sembrarSinNomina(tester);
    await jornadaMontarHome(tester);
    expect(find.text('Pagaron el mes'), findsOneWidget,
        reason: 'la tarjeta del entrenador se pintó y su '
            'dato público sigue');
    expect(find.textContaining('Mi base del mes'), findsNothing,
        reason: 'en la base la celda se pintaba sin '
            'compuerta: la base de nómina visible para '
            'cualquier entrenador');
    expect(tester.takeException(), isNull);
    await jornadaCerrarCascara(tester);
  });

  testWidgets(
      'M1-07 (control): con can_view_payroll, la celda '
      '«Mi base del mes» se pinta', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await jornadaMontarHome(tester);
    expect(find.textContaining('Mi base del mes'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await jornadaCerrarCascara(tester);
  });
}
