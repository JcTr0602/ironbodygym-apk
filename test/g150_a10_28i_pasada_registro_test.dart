/// A10-28·i (Gestión 1.50) — la pasada guiada solo cuenta
/// y avanza cuando el registro PERSISTE: si `alYaAvise`
/// devuelve false (la BD falló y `_setAtendido` ya no se
/// lo traga), «Ya avisé» no suma ni salta al siguiente;
/// y «Saltar» queda bloqueado mientras un registro está
/// en vuelo.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/bandeja_whatsapp.dart';

Map<String, dynamic> _aviso(String nombre) => {
      'tipo': 'vencido',
      'cliente_id': 7,
      'nombre': nombre,
      'telefono': '52222222',
      'detalle': 'Su mensualidad vence hoy',
      'mensaje': 'Hola',
    };

void main() {
  testWidgets('A10-28·i · registro que no persiste: no cuenta ni avanza',
      (tester) async {
    var intentos = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PasadaGuiadaScreen(
          avisos: [_aviso('Beto Pérez'), _aviso('Ana Díaz')],
          alAbrirWhatsApp: (a) async {},
          alYaAvise: (a) async {
            intentos++;
            return false; // la BD falló: no persistió
          },
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Cliente 1 de 2'), findsOneWidget);
    await tester.tap(find.text('Ya avisé'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(intentos, 1);
    // Sigue en el mismo cliente: no se contó como avisado.
    expect(find.text('Cliente 1 de 2'), findsOneWidget);
    expect(find.text('Beto Pérez'), findsWidgets);
  });

  testWidgets('A10-28·i · mientras registra, Saltar está deshabilitado',
      (tester) async {
    final enVuelo = Completer<bool>();
    await tester.pumpWidget(
      MaterialApp(
        home: PasadaGuiadaScreen(
          avisos: [_aviso('Beto Pérez'), _aviso('Ana Díaz')],
          alAbrirWhatsApp: (a) async {},
          alYaAvise: (a) => enVuelo.future,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Ya avisé'));
    await tester.pump();
    final botonSaltar = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Saltar este aviso'));
    expect(botonSaltar.onPressed, isNull);
    enVuelo.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Cliente 2 de 2'), findsOneWidget);
  });
}
