// F3B-04 (1.48): el historial de la ficha — «Cobrado en
// [mes]» como héroe del mes en curso y los fiados con
// subtotal, sin fecha inventada.
// 1.50 (B2a-07): la POSICIÓN de los fiados cambió por
// adjudicación del Bloque B: abren el historial como
// línea de estado, ya no lo cierran.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';

Map<String, dynamic> _pago(String fecha, double monto) => {
      'tipo': 'pago',
      'fecha': fecha,
      'titulo': 'Efectivo',
      'subtitulo': fecha,
      'trailing': '${monto.toInt()} CUP',
      'icono': Icons.payments_rounded,
      'color': Colors.green,
      'pago': {'metodo': 'efectivo', 'monto': monto},
    };

Map<String, dynamic> _fiado() => {
      'tipo': 'fiado',
      'fecha': '',
      'titulo': 'Suplemento fiado por pagar',
      'subtitulo': 'Deuda pendiente',
      'trailing': '900 CUP',
      'icono': Icons.receipt_long_rounded,
      'color': Colors.red,
    };

const _meses = [
  '', 'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
  'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre',
  'Diciembre',
];

void main() {
  test('grupoMesEnCursoFicha: encuentra el mes de ahora y solo ese',
      () {
    final grupos = gruposHistorialPorMes([
      _pago('2026-11-05', 1000),
      _pago('2026-12-05', 2500),
    ]);
    final g = grupoMesEnCursoFicha(
        grupos, DateTime(2026, 12, 10, 12));
    expect(g, isNotNull);
    expect(g!.titulo, 'Diciembre 2026');
    expect(g.sumaPagos, 2500);
    expect(
        grupoMesEnCursoFicha(grupos, DateTime(2026, 10, 1)), isNull);
  });

  testWidgets('sin héroe duplicado y fiados abriendo con subtotal',
      (tester) async {
    final ahora = ahoraHabana();
    final mesActual =
        '${ahora.year}-${ahora.month.toString().padLeft(2, '0')}';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TarjetaHistorialFicha(
              entradas: [
                _fiado(),
                _pago('$mesActual-05', 2500),
                _pago('2020-01-05', 1000),
              ],
              filtro: 'todo',
              onFiltro: (_) {},
              serviciosHist: const [],
              clienteId: 7,
              esAdmin: false,
              esOwner: true,
              onReenviarRecibo: (_) {},
              onVerComprobante: (_) {},
              onCorregirPago: (_) {},
              onConciliar: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 1.50 (B2b-03): el héroe «Cobrado en [mes]» murió —
    // duplicaba la cabecera del grupo del mes en curso.
    expect(find.textContaining('Cobrado en'), findsNothing);
    // La cifra vive en la cabecera del grupo del mes
    // («1 pago · 2.500 CUP»), no en un héroe aparte.
    expect(find.textContaining('2.500 CUP'), findsWidgets);

    // 1.50 (B2a-07): la línea de fiados ABRE el historial:
    // va ANTES de la cabecera del mes en curso.
    final cabMes = tester.getTopLeft(
        find.text('${_meses[ahora.month]} ${ahora.year}'));
    final cabFiados =
        tester.getTopLeft(find.text('Fiados por pagar'));
    expect(cabFiados.dy, lessThan(cabMes.dy));
    expect(find.text('Suplemento fiado por pagar'), findsOneWidget);
  });

  testWidgets('sin cobros este mes no hay héroe en cero',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: TarjetaHistorialFicha(
              entradas: [_pago('2020-01-05', 1000)],
              filtro: 'todo',
              onFiltro: (_) {},
              serviciosHist: const [],
              clienteId: 7,
              esAdmin: false,
              esOwner: true,
              onReenviarRecibo: (_) {},
              onVerComprobante: (_) {},
              onCorregirPago: (_) {},
              onConciliar: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Cobrado en'), findsNothing);
  });
}
