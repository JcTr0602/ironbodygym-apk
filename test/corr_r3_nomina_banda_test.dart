/// Corrección ronda 3 (Neon · gestion-tipo-sis) —
/// Nómina: la banda «NETO TOTAL DEL MES» suma sobre las
/// claves visibles; para un entrenador con permiso de
/// cifras la única clave es LA SUYA, y la banda duplicaba
/// su propia tarjeta con rótulo de total global.
///
/// Sin fuga (nunca sumó al otro entrenador): es un
/// rótulo engañoso, no un cálculo. La banda solo se
/// monta cuando suma a más de uno. Este test lo prueba
/// desde las dos sillas: el entrenador con cifras NO ve
/// banda; el dueño SÍ.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/nomina.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'jornada_ayudas.dart';

const _tidGabriel = 1403501391;

Future<void> _semilla(WidgetTester tester) async {
  await tester.runAsync(() async {
    await LocalDb.instance.setMeta(
        'usuarios_apk',
        jsonEncode([
          {
            'id': 'duany',
            'username': 'duany',
            'nombre': 'Duany',
            'telegram_id': 969869611,
          },
          {
            'id': 'gabriel',
            'username': 'gabriel',
            'nombre': 'Gabriel',
            'telegram_id': _tidGabriel,
          },
        ]));
    await LocalDb.instance.upsertMirror('pagos', 401, {
      'id': 401,
      'cliente_id': 31,
      'fecha': hoyHabanaIso(),
      'monto': 2000,
      'metodo': 'efectivo',
      'telegram_user_id': _tidGabriel,
      'registrado_por': 'Gabriel',
      'periodo': 'mensual',
    }, 1);
  });
}

Future<void> _permisosGabrielConCifras() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(
      'cache_permisos_entrenador_json@gabriel',
      jsonEncode({'can_ver_cifras': true}));
  await prefs.setBool('cache_entrenador_activo@gabriel', true);
  await prefs.setBool(
      'cache_entrenador_habilitado@gabriel', true);
  PermisosEntrenador().limpiar();
  await PermisosEntrenador().cargar();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-N3a · el entrenador con cifras NO ve la banda '
      '«total» (sería su propia cifra duplicada)',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await _permisosGabrielConCifras();
    expect(PermisosEntrenador().canVerCifras, isTrue);
    await _semilla(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const NominaScreen(),
    ));
    await jornadaDrenar(tester, vueltas: 8);
    expect(find.text('NETO TOTAL DEL MES'), findsNothing,
        reason: 'con una sola clave visible la banda no '
            'se monta');
  });

  testWidgets(
      'R3-N3b · el dueño SÍ ve la banda del total',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await _semilla(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const NominaScreen(),
    ));
    await jornadaEsperar(
        tester, find.text('NETO TOTAL DEL MES'));
  });
}
