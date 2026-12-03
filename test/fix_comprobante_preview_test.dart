// Campo de Jc (2026-12-03): la vista previa del comprobante
// de venta de suplementos salía ilegible en modo oscuro —
// solo se veían los emojis. Causa: la vista previa se pinta
// sobre AppColores.comprobanteFondo (claro FIJO, simula el
// papel que recibe el cliente en WhatsApp), pero el Text no
// llevaba estilo propio y heredaba el color del tema: en
// oscuro, blanco sobre fondo claro.
//
// El invariante que fija este test:
// 1. El par comprobanteTexto/comprobanteFondo contrasta de
//    sobra (WCAG ≥ 7:1).
// 2. Todo sitio de lib/ui que pinte sobre comprobanteFondo
//    aplica comprobanteTexto a su Text (barrido de código).
// 3. En AMBOS temas el Text de la vista previa resuelve el
//    color fijo oscuro (y un Text sin estilo en oscuro
//    resuelve el casi-blanco heredado: el mecanismo del
//    defecto, como control).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';

double _contraste(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('vista previa del comprobante (campo 2026-12-03)', () {
    test('comprobanteTexto contrasta sobre comprobanteFondo', () {
      expect(
        _contraste(
            AppColores.comprobanteTexto, AppColores.comprobanteFondo),
        greaterThanOrEqualTo(7.0),
        reason: 'el texto del comprobante va SIEMPRE en este '
            'oscuro fijo sobre el fondo claro fijo',
      );
    });

    test('todo uso de comprobanteFondo aplica comprobanteTexto',
        () {
      final infractores = <String>[];
      for (final entidad
          in Directory('lib/ui').listSync(recursive: true)) {
        if (entidad is! File || !entidad.path.endsWith('.dart')) {
          continue;
        }
        if (entidad.path.endsWith('diseno.dart')) continue;
        final fuente = entidad.readAsStringSync();
        var desde = 0;
        while (true) {
          final i = fuente.indexOf('AppColores.comprobanteFondo', desde);
          if (i < 0) break;
          final ventana = fuente.substring(
              i, (i + 900).clamp(0, fuente.length));
          if (!ventana.contains('AppColores.comprobanteTexto')) {
            infractores.add(entidad.path);
            break;
          }
          desde = i + 1;
        }
      }
      expect(infractores, isEmpty,
          reason: 'pintar sobre el fondo claro del comprobante '
              'sin el texto oscuro fijo deja la vista previa '
              'ilegible en modo oscuro');
    });

    for (final entrada in <String, ThemeData Function()>{
      'claro (sol)': AppTema.sol,
      'oscuro (tacticoOscuro)': AppTema.tacticoOscuro,
    }.entries) {
      testWidgets(
          'tema ${entrada.key}: el Text de la vista previa '
          'resuelve el oscuro fijo con contraste', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: entrada.value(),
            home: Scaffold(
              body: Container(
                color: AppColores.comprobanteFondo,
                child: Text(
                  'Comprobante de prueba',
                  style: AppTexto.cuerpo.copyWith(
                      color: AppColores.comprobanteTexto),
                ),
              ),
            ),
          ),
        );
        final texto =
            tester.widget<Text>(find.text('Comprobante de prueba'));
        expect(texto.style?.color, AppColores.comprobanteTexto);
        expect(
          _contraste(
              texto.style!.color!, AppColores.comprobanteFondo),
          greaterThanOrEqualTo(4.5),
        );
      });
    }

    testWidgets(
        'control: sin estilo, en oscuro el Text hereda un '
        'color casi blanco (el mecanismo del defecto)',
        (tester) async {
      Color? heredado;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTema.tacticoOscuro(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                heredado = DefaultTextStyle.of(ctx).style.color;
                return const Text('Sin estilo');
              },
            ),
          ),
        ),
      );
      expect(heredado, isNotNull);
      expect(
        _contraste(heredado!, AppColores.comprobanteFondo),
        lessThan(2.0),
        reason: 'esto es lo que pasaba antes de la corrección: '
            'el color heredado del tema oscuro no contrasta '
            'sobre el fondo claro del comprobante',
      );
    });
  });
}
