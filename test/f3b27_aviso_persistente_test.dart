// F3B-27 (Gestión 1.48, E-F3B-SIS): lo que exige un
// siguiente paso nunca va en un snack — umbral único
// de canal y tarjeta persistente con estado y acción.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/aviso_persistente.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  group('F3B-27 · umbral único de canal', () {
    test('algo cerrado va en snack', () {
      expect(canalDeAviso(cerrado: true), CanalAviso.snackCierre);
    });
    test('algo cerrado va en snack aunque suene a procedimiento', () {
      expect(canalDeAviso(cerrado: true, esProcedimiento: true),
          CanalAviso.snackCierre);
    });
    test('lo que exige un siguiente paso va en tarjeta persistente', () {
      expect(canalDeAviso(cerrado: false),
          CanalAviso.tarjetaPersistente);
    });
    test('el procedimiento paso a paso va en diálogo', () {
      expect(canalDeAviso(cerrado: false, esProcedimiento: true),
          CanalAviso.dialogoProcedimiento);
    });
  });

  group('F3B-27 · tarjeta persistente', () {
    testWidgets('pinta estado, texto y su única acción, y la acción dispara',
        (tester) async {
      var toques = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTema.oscuro(),
          home: Scaffold(
            body: TarjetaAvisoPersistente(
              icono: Icons.pin_rounded,
              titulo: 'Tu PIN rápido está dañado',
              texto: 'El bloqueo automático no se puede activar.',
              textoAccion: 'Reparar el PIN',
              onAccion: () => toques++,
              esError: true,
            ),
          ),
        ),
      );
      expect(find.text('Tu PIN rápido está dañado'), findsOneWidget);
      expect(find.text('El bloqueo automático no se puede activar.'),
          findsOneWidget);
      await tester.tap(find.text('Reparar el PIN'));
      expect(toques, 1);
    });
  });
}
