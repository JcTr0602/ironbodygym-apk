/// 1.22 Diseño Bloque 2 Paso 1: las secciones extraídas de
/// la Ficha (FilaInfoFicha, TarjetaHistorialFicha) son
/// vistas tontas — renderizan igual que los métodos
/// privados originales con los mismos datos.
/// 1.41 (G41-FICHA): BarraMesFicha y Resumen360Ficha
/// mueren como clases (la barra del período vive solo en
/// la cabecera y los agregados de por vida como líneas
/// dentro de la tarjeta del Historial): sus casos salen
/// y entra el de las líneas de histórico.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';

void main() {
  testWidgets('FilaInfoFicha: icono, etiqueta y valor', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: FilaInfoFicha(
          icono: Icons.badge_rounded,
          etiqueta: 'Carnet',
          valor: '950620',
        ),
      ),
    ));
    expect(find.text('Carnet'), findsOneWidget);
    expect(find.text('950620'), findsOneWidget);
    expect(find.byIcon(Icons.badge_rounded), findsOneWidget);
  });

  testWidgets('TarjetaHistorialFicha: vacío y con un pago',
      (t) async {
    Widget app(List<Map<String, dynamic>> entradas) => MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TarjetaHistorialFicha(
                entradas: entradas,
                filtro: 'todo',
                onFiltro: (_) {},
                serviciosHist: const [],
                clienteId: 1,
                esAdmin: false,
                esOwner: false,
                onReenviarRecibo: (_) {},
                onVerComprobante: (_) {},
                onCorregirPago: (_) {},
                onConciliar: (_) {},
              ),
            ),
          ),
        );
    await t.pumpWidget(app(const []));
    expect(find.text('Historial'), findsOneWidget);
    // 1.25 T117 (F1-38): con el filtro en «Todo» el vacío ya no
    // sugiere probar otro filtro: dice «Sin movimientos todavía».
    expect(find.text('Sin movimientos todavía'),
        findsOneWidget);

    await t.pumpWidget(app([
      {
        'tipo': 'pago',
        'titulo': 'Pago de mensualidad',
        'subtitulo': 'Efectivo',
        'trailing': '2000',
        'color': Colors.green,
        'icono': Icons.payments_rounded,
        'pago': {'metodo': 'efectivo', 'monto': 2000},
      },
    ]));
    expect(find.text('Pago de mensualidad'), findsOneWidget);
    // Sin rol admin/dueño no hay botones de corregir ni
    // conciliar; el recibo sí (pago real en efectivo).
    expect(find.byIcon(Icons.tune_rounded), findsNothing);
    expect(find.byIcon(Icons.fact_check_rounded), findsNothing);
    expect(find.byIcon(Icons.share_rounded), findsOneWidget);
  });

  // 1.41 (G41-FICHA): los agregados de por vida viven
  // como líneas con alcance declarado DENTRO de la
  // tarjeta del Historial, bajo su título — sin tarjeta
  // propia, sin «método preferido» y sin mini-gráfico.
  testWidgets(
      'TarjetaHistorialFicha: las líneas de histórico '
      'salen bajo el título', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: TarjetaHistorialFicha(
            entradas: <Map<String, dynamic>>[],
            filtro: 'todo',
            onFiltro: _sinOp,
            serviciosHist: [],
            clienteId: 1,
            esAdmin: false,
            esOwner: false,
            onReenviarRecibo: _sinOpMap,
            onVerComprobante: _sinOpStr,
            onCorregirPago: _sinOpMap,
            onConciliar: _sinOpMap,
            lineasHistorico: [
              'Cuotas (histórico): 7 pagos · 14.000 CUP',
              'Compras (histórico): 3.000 CUP · 20 USD',
            ],
          ),
        ),
      ),
    ));
    expect(find.text('Historial'), findsOneWidget);
    expect(find.text('Cuotas (histórico): 7 pagos · 14.000 CUP'),
        findsOneWidget);
    expect(find.text('Compras (histórico): 3.000 CUP · 20 USD'),
        findsOneWidget);
    // El método preferido y las cifras sueltas de la
    // antigua banda no existen en la tarjeta.
    expect(find.text('prefiere'), findsNothing);
    expect(find.text('CUP total'), findsNothing);
  });
}

void _sinOp(String _) {}
void _sinOpStr(String _) {}
void _sinOpMap(Map<String, dynamic> _) {}
