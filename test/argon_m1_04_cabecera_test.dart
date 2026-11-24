/// 1.39 (Argón M1-04): la cabecera de «Mi Turno Hoy»
/// metía en UNA fila el título, el chip de estado y el
/// botón de acción: a 360 dp, con el turno ABIERTO (chip
/// «Abierto ✓ HH:MM» + «Cerrar turno»), el título quedaba
/// estrangulado a ~15 dp — «Mi Turno…» ilegible justo en
/// el estado que más importa. La corrección baja el
/// botón a su propia fila, a la derecha.
///
/// El hueco de cobertura que lo dejó pasar: los tests de
/// la principal nueva montaban la Home de entrenador en
/// esqueleto (su _cargar nunca aterrizaba) y la tarjeta
/// financiera jamás se pintó con turno abierto. Este
/// cazador usa el arnés de Jornada (FFI NoIsolate: la
/// carga SÍ aterriza), siembra el turno de hoy ABIERTO en
/// la tabla local y monta la cáscara real a 360×800.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/home.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
  });

  testWidgets(
      'M1-04: a 360×800 con el turno abierto, el título '
      '«Mi Turno Hoy» se lee entero y «Cerrar turno» '
      'sigue presente', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    // Turno de HOY abierto (Gabriel, telegram 1403501391).
    final hoy = hoyHabanaIso();
    final d = await LocalDb.instance.db;
    await d.insert('turnos', {
      'turno_id': 'm1-04-hoy',
      'fecha_turno': hoy,
      'turno': 'manana',
      'hora_apertura': '${hoy}T07:05:00',
      'hora_cierre': null,
      'telegram_id': 1403501391,
      'estado': 'abierto_local',
      'cubre_a': null,
    });

    // Montaje de la cáscara real a 360×800 (jornadaMontarHome
    // fija 420: aquí se replican sus pasos con el viewport
    // estrecho del defecto).
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData(fontFamily: 'Roboto'),
        home: const HomeScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    await jornadaDescartarDialogos(tester);
    await jornadaDrenar(tester, vueltas: 6);
    await jornadaDescartarDialogos(tester);

    // La tarjeta financiera aterrizó con el turno abierto.
    await jornadaEsperar(tester, find.text('Cerrar turno'));
    expect(find.text('Cerrar turno'), findsOneWidget);
    final titulo = find.text('Mi Turno Hoy');
    expect(titulo, findsOneWidget);
    final ancho = tester.getSize(titulo).width;
    expect(ancho, greaterThan(60),
        reason: 'el título debe pintarse (casi) entero: '
            'en la base, con el chip y el botón en su '
            'misma fila, quedaba en ~15 dp con ellipsis');
    expect(tester.takeException(), isNull,
        reason: 'a 360×800 la cabecera no desborda');
    await jornadaCerrarCascara(tester);
  });
}
