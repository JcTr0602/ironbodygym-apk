/// Corrección ronda 3 (Neon · gestion-tipo-sis) —
/// Diálogo de pago: la cesión ADJ-SISG-06 se llevó el
/// Spacer de la fila «Pagado el:» sin dejar separación:
/// al elipsar, la fecha tocaba el lápiz de edición.
///
/// La fila lleva ahora un hueco fijo de 8 dp entre la
/// fecha y el icono. Este test abre el diálogo real
/// (pagoDialogo) y MIDE el hueco entre el campo de la
/// fecha y el lápiz.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/dialogo_pago.dart';

import 'jornada_ayudas.dart';

String _isoDentroDe(int dias) {
  final d = DateTime.now().add(Duration(days: dias));
  String dos(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${dos(d.month)}-${dos(d.day)}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets(
      'R3-P1 · entre la fecha «Pagado el» y el lápiz hay '
      '8 dp de hueco', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    await tester.runAsync(() async {
      await LocalDb.instance.setAjustes({
        'metodos_aceptados': ['transferencia'],
        'transferencia': 2500,
      });
      await LocalDb.instance.upsertMirror('clientes', 10, {
        'id': 10,
        'nombre': 'Cliente Banco',
        'estado': 'activo',
        'pagado_hasta': _isoDentroDe(7),
      }, 1);
    });
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => pagoDialogo(ctx, {
                'id': 10,
                'nombre': 'Cliente Banco',
                'estado': 'activo',
                'pagado_hasta': _isoDentroDe(7),
              }),
              child: const Text('cobrar'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('cobrar'));
    await jornadaEsperar(
        tester, find.textContaining('Pagado el:'));
    // Desbordes de fuente de prueba ajenos a esta fila:
    // se drenan como en campo_g15.
    while (tester.takeException() != null) {}

    final textoFecha = find.textContaining('Pagado el:');
    final fila = find.ancestor(
        of: textoFecha, matching: find.byType(Row));
    final lapiz = find.descendant(
        of: fila,
        matching: find.byIcon(Icons.edit_rounded));
    expect(lapiz, findsOneWidget);
    final hueco = tester.getRect(lapiz).left -
        tester.getRect(textoFecha).right;
    expect(hueco, closeTo(8, 1.5),
        reason: 'la fecha no toca el lápiz: hueco de '
            '$hueco dp (antes 0)');
    // Drenaje de teardown (deuda cat. 10): temporizador
    // de un disparo de las cargas del diálogo pendiente
    // al desmontar el árbol.
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
  });
}
