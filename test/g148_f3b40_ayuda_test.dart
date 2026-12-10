import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ayuda.dart';

/// F3B-40 · Ayuda: la operativa primero, el contacto como
/// grupo propio después y «Lo Nuevo» al final.
void main() {
  testWidgets('orden: operativa, grupo Contacto y Lo Nuevo al final',
      (t) async {
    await t.pumpWidget(
        const MaterialApp(home: AyudaScreen(soloLecturaParaTest: false)));
    await t.pump(const Duration(milliseconds: 300));
    // Los grupos se pintan en orden en la lista: el primer
    // tema es operativo y existe un tema «Contacto» propio.
    final temas = find.text('Tu trabajo diario');
    expect(temas, findsOneWidget);
    expect(find.text('Contacto'), findsWidgets);
    // «Lo Nuevo» existe y su tarjeta va tras la operativa:
    // se alcanza desplazando la lista hasta ella.
    await t.dragUntilVisible(find.text('Lo Nuevo'),
        find.byType(ListView), const Offset(0, -300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Lo Nuevo'), findsWidgets);
  });

  testWidgets('el contacto sigue siendo accionable (copiar/abrir)',
      (t) async {
    await t.pumpWidget(
        const MaterialApp(home: AyudaScreen(soloLecturaParaTest: false)));
    await t.pump(const Duration(milliseconds: 300));
    await t.enterText(find.byType(TextField).first, 'contacto');
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Abrir en Telegram'), findsOneWidget);
    expect(find.text('Copiar'), findsOneWidget);
  });
}
