/// 1.50 (B9b-16, MATIZADA) — la celda urgente dice su
/// urgencia también en la cifra (rol de texto de
/// alerta), no solo en el fondo al 0,12. (Los dorados de
/// cabecera/reportes son el dinero Plus, no navegación:
/// no se tocan.)
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/tarjeta_invitados_plus.dart';

final _ahora = DateTime(2026, 12, 1, 12);

void main() {
  testWidgets('B9b-16: la cifra urgente va en alerta',
      (tester) async {
    final foto = FotoInvitadosInicio(
      resumen: const InvitadosConteos(
          total: 9, plus: 2, plusPorVencer: 1, porExpirar: 3,
          nuevos: 4),
      pendientes: const [],
      vencidos: const [],
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: TarjetaInvitadosPlus(
            foto: foto,
            ahora: _ahora,
            onAbrirLista: (_) {},
            onAbrirReportes: () {},
            onReintentar: () {},
          ),
        ),
      ),
    ));
    await tester.pump();
    final celdas = celdasInvitadosInicio(foto);
    final urgente = celdas.firstWhere((c) => c.urgente);
    final ctx = tester.element(
        find.byKey(const ValueKey('invitados-inicio-tarjeta')));
    final t = tester.widget<Text>(find.text(urgente.valorTxt));
    expect(t.style?.color, AppColores.alertaTexto(ctx));
    // Una celda no urgente no lleva el color de alerta.
    final normal = celdas.firstWhere((c) => !c.urgente);
    final t2 = tester.widget<Text>(find.text(normal.valorTxt));
    expect(t2.style?.color, isNot(AppColores.alertaTexto(ctx)));
  });
}
