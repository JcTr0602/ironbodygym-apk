/// 1.50 (B9b-15, MATIZADA) — sin el sufijo «· sin
/// verificar» repetido en la etiqueta de CADA celda: el
/// estado se dice una vez en la franja única con su
/// Reintentar (F2D-20) y la cifra sigue atenuada.
/// Fixtures de inv_inicio_g142_test.dart.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/tarjeta_invitados_plus.dart';

final _ahora = DateTime(2026, 12, 1, 12);

void main() {
  testWidgets('B9b-15: etiquetas sin sufijo repetido',
      (tester) async {
    final foto = FotoInvitadosInicio(
      resumen: const InvitadosConteos(
          total: 9, plus: 2, plusPorVencer: 1, porExpirar: 3,
          nuevos: 4),
      resumenSinVerificar: true,
      pendientes: const [],
      vencidos: const [],
    );
    await tester.pumpWidget(MaterialApp(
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
    // Ninguna etiqueta de celda lleva el sufijo.
    expect(find.textContaining('· sin verificar'), findsNothing);
    // La franja única sí dice el estado, con su reintento.
    expect(find.textContaining('Sin verificar'), findsOneWidget);
    expect(find.text('Reintentar'), findsOneWidget);
  });
}
