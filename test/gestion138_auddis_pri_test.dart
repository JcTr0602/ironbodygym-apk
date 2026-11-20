/// 1.38 (auditoría de diseño, zona PRI) — correcciones:
///
/// - DES-PR-01 (Riesgo): el orden de la lista deja de ser
///   dos ChoiceChip permanentes («Por días»/«Por total»)
///   apretando al buscador en la misma fila a 360 dp y
///   pasa a UN botón que resume su estado y despliega el
///   menú (regla de la casa: lo ocasional, plegado tras un
///   botón que resume su estado).
/// - DES-PR-02 (editores de Guía y GymPedia): los textos
///   secundarios con `Colors.grey` fijo (#9E9E9E: 2,68:1
///   sobre blanco, ilegible en claro para texto pequeño)
///   pasan al token `AppColores.textoSecundario(context)`,
///   como el resto de la casa en claro y oscuro.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/riesgo.dart';

void main() {
  group('DES-PR-01 · orden de Riesgo plegado', () {
    test('la etiqueta resume el orden activo', () {
      expect(etiquetaOrdenRiesgo(true), 'Por días');
      expect(etiquetaOrdenRiesgo(false), 'Por total');
    });

    test('contrato de fuente: un solo botón-menú, sin chips', () {
      final src =
          File('lib/ui/riesgo.dart').readAsStringSync();
      expect(src.contains("ValueKey('riesgo-orden')"), isTrue,
          reason: 'el botón de orden lleva su clave estable');
      expect(src.contains('PopupMenuButton<bool>'), isTrue);
      expect(src.contains('ChoiceChip('), isFalse,
          reason: 'fuera el reguero de chips de orden');
      expect(src.contains('Orden: '), isTrue,
          reason: 'el botón resume su estado en su etiqueta');
    });
  });

  group('DES-PR-03 · filtro por equipo de Guía con estado', () {
    test('contrato de fuente: FilterChip seleccionado visible', () {
      final src =
          File('lib/ui/guia_lista.dart').readAsStringSync();
      expect(src.contains('selected: _grupoFiltro == g'), isTrue,
          reason: 'el chip enseña el filtro activo');
    });
  });

  group('DES-PR-02 · texto secundario con token en editores', () {
    for (final ruta in [
      'lib/ui/guia_editor.dart',
      'lib/ui/gympedia_editor.dart',
    ]) {
      test('$ruta sin Colors.grey en estilos de texto', () {
        final src = File(ruta).readAsStringSync();
        expect(src.contains('TextStyle(color: Colors.grey)'),
            isFalse);
        expect(
            src.contains('copyWith(color: Colors.grey)'), isFalse);
        expect(src.contains('AppColores.textoSecundario(context)'),
            isTrue);
      });
    }
  });
}
