/// Pieza-2 (Gestión 1.48): la tarjeta «Invitados · App Plus»
/// se pinta en estado «cargando» mientras el primer pase de
/// datos del dueño no completa, en vez de dejar el hueco
/// vacío que parecía una desaparición.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/tarjeta_invitados_plus.dart';

void main() {
  test('sin foto y dueño: la tarjeta va en estado cargando', () {
    expect(
        tarjetaInvitadosEnCargando(esDueno: true, tieneFoto: false),
        isTrue);
  });

  test('con foto (aunque sea la guardada): manda la tarjeta normal', () {
    expect(
        tarjetaInvitadosEnCargando(esDueno: true, tieneFoto: true),
        isFalse);
  });

  test('sin ser dueño no hay tarjeta ni en carga', () {
    expect(
        tarjetaInvitadosEnCargando(esDueno: false, tieneFoto: false),
        isFalse);
  });

  testWidgets('la tarjeta cargando pinta cabecera y señal de carga, '
      'sin afirmar cifras', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: TarjetaInvitadosPlusCargando()),
    ));
    expect(find.byKey(const ValueKey('invitados-inicio-cargando')),
        findsOneWidget);
    expect(find.text('Invitados · App Plus'), findsOneWidget);
    expect(find.text('Cargando invitados y Plus…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    // Ninguna cifra ni «todo en orden» mientras carga.
    expect(find.textContaining('Todo en orden'), findsNothing);
    expect(find.textContaining('reportes'), findsNothing);
  });
}
