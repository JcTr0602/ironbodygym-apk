// 20×20 · Tramo 4 · Grupo 7 (altas-confirmacion): S04-13 y
// S04-18. Pines de fuente sobre inscribir.dart y el diálogo
// de confirmación + widget del diálogo con las filas nuevas.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/dialogo_confirmar_inscripcion.dart';

void main() {
  final insc = File('lib/ui/inscribir.dart').readAsStringSync();
  final dlg =
      File('lib/ui/dialogo_confirmar_inscripcion.dart').readAsStringSync();

  group('S04-13 · la confirmación enumera lo que el payload envía', () {
    test('el diálogo acepta y pinta menor, acceso y notas', () {
      expect(dlg, contains('final bool esMenor;'));
      expect(dlg, contains('final bool crearAccesoApp;'));
      expect(dlg, contains('final String notas;'));
      expect(dlg, contains("'Menor'"));
      expect(dlg, contains("'Acceso a la app'"));
      expect(dlg, contains("'Notas'"));
      // Filas solo cuando aplican: guardas presentes.
      expect(dlg, contains('if (esMenor)'));
      expect(dlg, contains('if (crearAccesoApp)'));
      expect(dlg, contains('if (notas.trim().isNotEmpty)'));
    });

    test('ambos flujos (Casa y normal) pasan los tres datos', () {
      final pases = 'esMenor: _esMenor'.allMatches(insc).length;
      expect(pases, 2,
          reason: 'la llamada de la Casa y la normal los pasan');
      expect(
          'crearAccesoApp: _crearAccesoApp'.allMatches(insc).length, 2);
      expect('notas: _notas.text.trim()'.allMatches(insc).length, 2);
    });
  });

  group('S04-18 · la fecha de inicio se captura una sola vez', () {
    test('el flujo captura inicioIso y lo usa en anuncio y payload', () {
      expect(insc, contains('final inicioIso = _inicioIso;'));
      expect(insc,
          contains('_validoHastaInscripcion(dias, desdeIso: inicioIso)'));
      expect(insc, contains("'Desde hoy, \${fmtFecha(inicioIso)}'"));
      expect(insc, contains("'fecha': inicioIso,"));
      // El anuncio ya no recalcula hoyHabanaIso() por su cuenta.
      expect(insc.contains("'Desde hoy, \${fmtFecha(hoyHabanaIso())}'"),
          isFalse);
    });

    test('el helper acepta la fecha capturada', () {
      expect(
          insc,
          contains(
              'String _validoHastaInscripcion(int dias, {String? desdeIso})'));
    });
  });

  group('widget · el diálogo enseña las filas nuevas', () {
    testWidgets('con menor, acceso y notas: las tres filas se ven',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: DialogoConfirmarInscripcion(
            nombre: 'Ana',
            esMenor: true,
            crearAccesoApp: true,
            notas: 'Viene por las mañanas',
          ),
        ),
      ));
      expect(find.text('Menor'), findsOneWidget);
      expect(find.text('Acceso a la app'), findsOneWidget);
      expect(find.text('Notas'), findsOneWidget);
      expect(find.text('Viene por las mañanas'), findsOneWidget);
    });

    testWidgets('sin menor ni acceso ni notas: ninguna fila',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: DialogoConfirmarInscripcion(nombre: 'Ana'),
        ),
      ));
      expect(find.text('Menor'), findsNothing);
      expect(find.text('Acceso a la app'), findsNothing);
      expect(find.text('Notas'), findsNothing);
    });
  });
}
