/// Corrección ronda 3 (Neon · gestion-tipo-sis) —
/// FilaAccionesVenta (componentes.dart):
/// 1. Las decisiones corta/apilar se tomaban del ancho
///    de PANTALLA (MediaQuery) y no del ancho real
///    disponible: dentro de un contenedor estrecho la
///    fila se comportaba como si fuera ancha. Ahora
///    manda el LayoutBuilder.
/// 2. El recorte del degradado usaba el literal 30 en
///    vez del token de píldora AppRadio.circular (999).
/// 3. Sin icono, FilledButton.icon recibía un
///    SizedBox.shrink() y conservaba el espaciador
///    interno: la etiqueta salía descentrada. Ahora sin
///    icono se usa el botón plano.
///
/// Tests de widget puros sobre el componente ensamblado.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

Widget _host(Widget hijo, {double ancho = 300}) {
  return MaterialApp(
    theme: ThemeData(fontFamily: 'Roboto'),
    home: Scaffold(
      body: Center(
        child: SizedBox(width: ancho, child: hijo),
      ),
    ),
  );
}

AccionVenta _accion(String etiqueta,
        {IconData? icono,
        String? subtexto,
        Gradient? degradado}) =>
    AccionVenta(
      etiqueta: etiqueta,
      icono: icono,
      subtexto: subtexto,
      degradado: degradado,
      color: Colors.orange,
      onPressed: () {},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'R3-C1a · en un contenedor de 300 dp la fila se '
      'APILA aunque la pantalla sea ancha', (tester) async {
    await tester.pumpWidget(_host(FilaAccionesVenta(acciones: [
      _accion('Vender dosis', icono: Icons.add_rounded),
      _accion('Vender agua', icono: Icons.water_drop_rounded),
    ])));
    await tester.pump();
    final a = tester.getRect(find.text('Vender dosis'));
    final b = tester.getRect(find.text('Vender agua'));
    expect(b.top, greaterThan(a.bottom),
        reason: 'apiladas en columna (ancho real 300 < 340); '
            'con MediaQuery (800) salían en fila apretada');
    expect(b.left, closeTo(a.left, 30),
        reason: 'la columna comparte el borde izquierdo');
  });

  testWidgets(
      'R3-C1b · el recorte del degradado usa el token de '
      'píldora de la casa', (tester) async {
    await tester.pumpWidget(_host(
        FilaAccionesVenta(acciones: [
          _accion('Vender',
              icono: Icons.add_rounded,
              subtexto: 'con subtexto',
              degradado: const LinearGradient(
                  colors: [Colors.orange, Colors.deepOrange])),
        ]),
        ancho: 360));
    await tester.pump();
    final recorte = tester.widget<ClipRRect>(
        find.byType(ClipRRect).first);
    expect(recorte.borderRadius,
        BorderRadius.circular(AppRadio.circular),
        reason: 'radio token (999), no el literal 30');
  });

  testWidgets(
      'R3-C1c · sin icono la etiqueta va centrada en su '
      'botón', (tester) async {
    await tester.pumpWidget(_host(
        FilaAccionesVenta(acciones: [
          _accion('Solo texto'),
        ]),
        ancho: 360));
    await tester.pump();
    final boton = find.byType(FilledButton);
    expect(boton, findsOneWidget);
    final centroBoton = tester.getRect(boton).center.dx;
    final centroEtiqueta =
        tester.getRect(find.text('Solo texto')).center.dx;
    expect((centroEtiqueta - centroBoton).abs(), lessThan(2),
        reason: 'etiqueta centrada (diferencia '
            '${centroEtiqueta - centroBoton} dp); con el '
            'espaciador fantasma salía corrida a la derecha');
  });
}
