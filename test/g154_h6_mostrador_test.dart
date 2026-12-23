/// 1.54 (banco 1.53, H6): «Mostrador» se partía en dos líneas
/// en su celda del Dock a 360 dp («Mostrado/r»). La cura libera
/// ancho en los rellenos horizontales de la celda y de la
/// pastilla, sin tocar la tipografía ni volver al scaleDown.
/// Cazador: a 360 dp la etiqueta ocupa UNA línea y no salta
/// ninguna excepción de desborde.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/marco.dart';

/// La fuente REAL de la casa (Manrope, la familia de cuerpo
/// de diseno.dart) y su fallback Roboto — receta del arnés
/// de g41_recogida_dock: medir con el glifo de reserva del
/// arnés (1 em por carácter) fabrica desbordes fantasma.
Future<void> _cargarFuentes() async {
  final loaderManrope = FontLoader('Manrope');
  for (final f in [
    'Manrope-Regular.ttf',
    'Manrope-Medium.ttf',
    'Manrope-SemiBold.ttf',
    'Manrope-Bold.ttf',
    'Manrope-ExtraBold.ttf',
  ]) {
    final bytes = await File('assets/fonts/$f').readAsBytes();
    loaderManrope.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loaderManrope.load();
  final loaderRoboto = FontLoader('Roboto');
  const dir =
      '/home/hatch/flutter-sdk/flutter/bin/cache/artifacts/material_fonts';
  for (final f in [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
  ]) {
    final bytes = await File('$dir/$f').readAsBytes();
    loaderRoboto.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loaderRoboto.load();
}

void main() {
  setUpAll(_cargarFuentes);
  testWidgets('H6: «Mostrador» cabe en una línea a 360 dp', (t) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: const SizedBox(),
        bottomNavigationBar: BarraPilares(
          activo: 0,
          esDueno: true,
          urgencias: 0,
          onTap: (_) {},
        ),
      ),
    ));
    await t.pump();

    final mostrador = find.text('Mostrador');
    expect(mostrador, findsOneWidget);
    final widgetTexto = t.widget<Text>(mostrador);
    final fuente = widgetTexto.style?.fontSize ?? 12.0;
    final escala = MediaQuery.of(t.element(mostrador)).textScaler.scale(1);
    final altura = t.getSize(mostrador).height;
    expect(altura, lessThanOrEqualTo(1.5 * fuente * escala),
        reason: 'una línea de «Mostrador» mide ~1 línea de su '
            'fuente; dos líneas medirían ~2');
    expect(t.takeException(), isNull,
        reason: 'sin excepción de desborde a 360 dp');
  });
}
