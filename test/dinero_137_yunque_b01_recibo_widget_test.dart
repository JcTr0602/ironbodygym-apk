/// Yunque 1.37 · Corrección B-01 (camino completo, widget):
/// con el libro de adelantos ilegible, el texto que sale por
/// «Copiar recibo» en Mi Nómina lleva la marca de parcial —
/// es el texto que el entrenador puede reenviar, así que es
/// ahí donde la marca importa. La costura del fallo es la
/// misma de `dinero_137_nomina_test.dart` (se rompe la tabla
/// del snapshot en una BD propia de este archivo).
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/mi_nomina.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('libro ilegible: el recibo copiado sale marcado parcial',
      (tester) async {
    String? textoPortapapeles;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        textoPortapapeles =
            (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await jornadaPreparar(tester);
    await jornadaSesionEntrenador(tester);
    await tester.runAsync(() async {
      final d = await LocalDb.instance.db;
      await d.execute('DROP TABLE nomina_liquidada_snapshot');
    });
    jornadaViewport(tester);
    await tester.pumpWidget(const MaterialApp(home: MiNominaScreen()));
    await jornadaDrenar(tester, vueltas: 10);
    // La tarjeta marca parcial (esto ya lo cubría 137-11)…
    await jornadaEsperar(
        tester, find.textContaining('este neto NO los descuenta'));
    // …y el recibo exportable debe heredar la marca.
    await tester.scrollUntilVisible(find.text('Copiar recibo'), 300);
    await jornadaDrenar(tester, vueltas: 4);
    await tester.tap(find.text('Copiar recibo'));
    await jornadaDrenar(tester, vueltas: 6);

    expect(textoPortapapeles, isNotNull,
        reason: 'el botón Copiar recibo debió escribir el portapapeles');
    final r = textoPortapapeles!;
    expect(r, contains('NETO PARCIAL'),
        reason: 'el recibo reenviado no puede salir como neto bueno');
    expect(r, contains('NO descuenta'));
    expect(r, isNot(contains('Adelantos del mes: -0')),
        reason: 'sin ceros fingidos de un libro que no se leyó');
    expect(r, isNot(contains('Deuda arrastrada: -0')));
    expect(tester.takeException(), isNull);
  });
}
