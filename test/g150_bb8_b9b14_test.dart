/// 1.50 (B9b-14, CONFIRMADA) — la frase de los reportes
/// por confirmar lleva el IMPORTE primero: es el dato
/// protagonista y la fila se pinta a 2 líneas con
/// elipsis; al final, la elipsis se comía el dinero.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/plus_reportes.dart';
import 'package:ironbody_gym/ui/tarjeta_invitados_plus.dart';

ReportePlus _reporte(String id, double monto) => ReportePlus(
      id: id,
      invitadoId: 'inv-$id',
      nombre: 'Invitado $id',
      telefono: '58191577',
      monto: monto,
      referencia: 'REF$id',
      banco: 'BANDEC',
      movilOrigen: '58191577',
      creadoEn: DateTime(2026, 12, 1, 10),
    );

void main() {
  test('B9b-14: el importe abre la frase', () {
    final foto = FotoInvitadosInicio(
      pendientes: [_reporte('1', 1000), _reporte('2', 2000)],
    );
    final t = textoReportesPorConfirmar(foto);
    expect(t, '3.000 CUP por confirmar · 2 reportes');
    expect(t.indexOf('3.000'), lessThan(t.indexOf('reportes')));
  });

  testWidgets('B9b-14: la fila enseña la frase con el importe',
      (tester) async {
    final foto = FotoInvitadosInicio(
      resumen: const InvitadosConteos(
          total: 9, plus: 2, plusPorVencer: 1, porExpirar: 3,
          nuevos: 4),
      pendientes: [_reporte('1', 3000)],
      vencidos: const [],
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: TarjetaInvitadosPlus(
            foto: foto,
            ahora: DateTime(2026, 12, 1, 12),
            onAbrirLista: (_) {},
            onAbrirReportes: () {},
            onReintentar: () {},
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('3.000 CUP por confirmar · 1 reporte'),
        findsOneWidget);
  });
}
