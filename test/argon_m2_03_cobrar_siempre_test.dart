// ARGÓN M2-03 (CONFIRMADO pleno) — con una transferencia
// sin conciliar, la barra fija de la ficha pintaba SOLO
// «Conciliar» y el botón «Cobrar» desaparecía de la ficha
// entera, contra la Decisión 1 de la casa: «Cobrar» es el
// primario de la ficha SIEMPRE (salvo Cuenta a la Casa).
//
// Cazador: ficha del dueño con una transferencia en
// conciliación pendiente → la barra enseña «Cobrar» como
// BotonPrimario Y «Conciliar» como secundario, a la vez.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/ficha.dart';

import 'jornada_ayudas.dart';

String _iso(DateTime d) => isoHabana(d).substring(0, 10);

Future<void> _drenar(WidgetTester tester,
    {int vueltas = 10, int ms = 100}) async {
  for (var i = 0; i < vueltas; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration(milliseconds: ms));
    });
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _quemarTimers(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump(const Duration(seconds: 10));
  }
}

void main() {
  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
  });

  testWidgets('con transferencia por conciliar, la barra '
      'trae «Cobrar» primario y «Conciliar» secundario',
      (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final hoy = ahoraHabana();
    await tester.runAsync(() async {
      await LocalDb.instance.upsertMirror('clientes', 61, {
        'id': 61,
        'nombre': 'Conciliar M2',
        'estado': 'activo',
        'pagado_hasta': _iso(hoy.add(const Duration(days: 20))),
        'telefono': '58112233',
        'carnet': '900115',
        'sexo': 'M',
      }, 1);
      await LocalDb.instance.upsertMirror('pagos', 961, {
        'id': 961,
        'cliente_id': 61,
        'fecha': _iso(hoy.subtract(const Duration(days: 3))),
        'monto': 2500,
        'metodo': 'transferencia',
        'conciliacion': 'pendiente',
        'telegram_user_id': 735772141,
      }, 1);
    });
    jornadaViewport(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: const FichaScreen(clienteId: 61),
    ));
    await _drenar(tester);
    expect(find.widgetWithText(BotonPrimario, 'Cobrar'),
        findsOneWidget,
        reason: '«Cobrar» es el primario de la ficha SIEMPRE, '
            'también con una transferencia por conciliar');
    expect(find.widgetWithText(BotonSecundario, 'Conciliar'),
        findsOneWidget,
        reason: '«Conciliar» acompaña como secundario, no '
            'sustituye al cobro');
    await _quemarTimers(tester);
  });
}
