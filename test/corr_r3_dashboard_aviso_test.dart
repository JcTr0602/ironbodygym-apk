/// Corrección ronda 3 (Neon · gestion-tipo-sis) —
/// Dashboard (SISG-07): el aviso «Pendiente sin
/// verificar: la última lectura falló.» omitía el tercer
/// término de la fórmula común del cero que su propio
/// comentario declara (qué se revisó + cero afirmado o
/// fuente sin verificar + QUÉ SIGUE). La frase lleva
/// ahora el paso siguiente veraz de esta pantalla:
/// «Desliza hacia abajo para reintentar.» (la pantalla
/// se refresca con RefrescoIron).
///
/// Forzar el fallo de carga de forma determinista no es
/// viable en el arnés (la carga degrada sin lanzar), así
/// que este test fija la otra rama del mismo Text: con la
/// lectura sana, el entrenador sin pendiente sigue
/// viendo «Nada pendiente. Todo entregado.» y NUNCA el
/// aviso de sin verificar. La rama de fallo queda
/// verificada en el código (dashboard.dart, el Text de
/// «Mi pendiente»).
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/ui/dashboard.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'jornada_ayudas.dart';

/// El panel del entrenador solo enseña «Mis cobros» y
/// «Mi pendiente» con el permiso de cifras activo; sin
/// él pinta la vista restringida.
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
      'R3-D1 · con la lectura sana, «Mi pendiente» afirma '
      'el cero y no enseña el aviso de sin verificar',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await _permisosGabrielConCifras();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const DashboardScreen(),
    ));
    await jornadaDrenar(tester, vueltas: 8);
    await tester.scrollUntilVisible(
        find.text('Nada pendiente. Todo entregado.'), 160,
        maxScrolls: 30);
    expect(find.text('Nada pendiente. Todo entregado.'),
        findsOneWidget);
    expect(
        find.textContaining('Pendiente sin verificar'),
        findsNothing,
        reason: 'sin fallo de carga no hay aviso de '
            'sin verificar');
  });
}
