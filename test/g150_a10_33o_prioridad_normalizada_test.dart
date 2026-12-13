// 1.50 · A10-33·o: color y etiqueta de la prioridad de
// la tarjeta de incidencia juzgan el MISMO valor
// normalizado (trim + minúsculas): «ALTA» y « alta »
// son la prioridad alta de siempre en ambos.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/modelos/incidencia.dart';
import 'package:ironbody_gym/ui/incidencias/widgets/tarjeta_incidencia.dart';

Incidencia _inc(String prioridad) => Incidencia(
      id: 'i1',
      descripcion: 'Foco fundido',
      prioridad: prioridad,
      estado: 'pendiente',
      creadaPor: 'dueno',
      creadaEn: DateTime(2026, 12, 1),
    );

void main() {
  group('A10-33·o · prioridadIncidenciaNormalizada', () {
    test('recorta y baja a minúsculas', () {
      expect(prioridadIncidenciaNormalizada('  ALTA '), 'alta');
      expect(prioridadIncidenciaNormalizada('Media'), 'media');
      expect(prioridadIncidenciaNormalizada('baja'), 'baja');
      expect(prioridadIncidenciaNormalizada('   '), '');
    });
  });

  group('A10-33·o · la tarjeta pinta igual la prioridad sucia', () {
    testWidgets('« ALTA » se etiqueta Alta', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TarjetaIncidencia(
            incidencia: _inc(' ALTA '),
            onTap: () {},
          ),
        ),
      ));
      expect(find.text('Alta'), findsOneWidget);
    });

    testWidgets('«media» y « MEDIA » coinciden', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TarjetaIncidencia(
            incidencia: _inc(' MEDIA '),
            onTap: () {},
          ),
        ),
      ));
      expect(find.text('Media'), findsOneWidget);
    });
  });
}
