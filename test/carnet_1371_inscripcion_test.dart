/// 1.37.1 · REGRESIÓN del caso real que motivó la
/// rectificación del carnet (Jc, 2026-11-20).
///
/// El 2026-11-19 Duany inscribió a Elaine Silva Isnagas
/// con el carnet «0809062234» (10 dígitos): el servidor
/// con el contrato de la 1.37 (solo 6, u 11 con fecha
/// real) rebotó la op entera y la clienta quedó sin
/// inscribir; la app 1.37 además bloqueaba el guardado
/// en el teléfono con «Carnet inválido: 6 u 11 dígitos».
/// Jc rectificó: «por esa tontería no pueden fallar las
/// inscripciones» — el servidor guarda el carnet tal
/// cual (con aviso «conviene revisarlo» si no son 6/11)
/// y la app ya no tiene puerta de formato.
///
/// Este guion repite el caso EXACTO sobre la pantalla
/// ensamblada: mismo nombre, mismo teléfono, mismo
/// carnet de 10 dígitos, mensual en efectivo de 2000 —
/// y la inscripción nace, con el carnet tal cual en el
/// payload de la op.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/inscribir.dart';

import 'jornada_ayudas.dart';

Widget _hostInscribir() {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                    builder: (_) => const InscribirScreen())),
            child: const Text('abrir'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  group('1.37.1 · el carnet de 10 dígitos ya no rebota', () {
    testWidgets(
        'inscribir a Elaine Silva Isnagas con «0809062234»: '
        'la op nace y el carnet sale tal cual en el payload',
        (tester) async {
      await jornadaPreparar(tester);
      // El caso real lo inscribió un entrenador (Duany).
      await jornadaSesionEntrenador(tester);
      jornadaViewport(tester);
      final toques = ContadorToques();

      await tester.pumpWidget(_hostInscribir());
      await toques.tap(tester, find.text('abrir'));
      await jornadaDrenar(tester);
      await jornadaEsperar(tester, find.text('Guardar inscripción'));

      await toques.campo(
          tester, find.byType(TextField).at(0), 'Elaine Silva Isnagas');
      await toques.campo(
          tester, find.byType(TextField).at(1), '53885321');
      await toques.campo(
          tester, find.byType(TextField).at(2), '0809062234');
      await tester.pumpAndSettle();
      expect(find.textContaining('Carnet inválido'), findsNothing,
          reason: 'el error de campo por formato desapareció: '
              'teclear un carnet de 10 dígitos no marca error');

      await toques.scrollHasta(tester, find.text('Guardar inscripción'));
      await toques.tap(tester, find.text('Guardar inscripción'));
      await jornadaEsperar(tester, find.text('Confirmar'));
      await toques.tap(tester, find.text('Confirmar'));
      await jornadaDrenar(tester, vueltas: 8);
      await tester.pumpAndSettle();
      expect(find.byType(InscribirScreen), findsNothing,
          reason: 'al confirmar, la pantalla se cierra: la '
              'inscripción no rebotó en el teléfono');

      final ops = await jornadaOpsTodas('inscribir');
      expect(ops, hasLength(1),
          reason: 'la op de inscripción nació (con la 1.37 '
              'el guardado ni siquiera llegaba a encolar)');
      final payload = jornadaPayloadDe(ops.single);
      expect(payload['nombre'], 'Elaine Silva Isnagas');
      expect(payload['carnet'], '0809062234',
          reason: 'el carnet de 10 dígitos sale TAL CUAL en '
              'el payload, sin recorte ni reformateo: el '
              'servidor rectificado lo guarda como vino');
      expect(payload['telefono'], '53885321');
      expect(payload['metodo_pago'], 'efectivo');
      expect((payload['precio_aplicado'] as num).toInt(), 2000);
      await jornadaCerrarCascara(tester);
    });
  });
}
