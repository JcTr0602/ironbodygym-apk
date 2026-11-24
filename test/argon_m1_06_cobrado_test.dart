/// 1.39 (Argón M1-06): la puerta «Cobrado hoy» de la
/// Zona 1 solo era tocable en los DÍGITOS del importe
/// (el InkWell envolvía el Text de la cifra); el rótulo
/// y el resto del módulo —la mayoría de su superficie—
/// eran zona muerta al dedo, y sin chevron, a diferencia
/// de su puerta hermana «Por recoger» (fila entera +
/// chevron). La corrección hace la tarjeta entera la
/// puerta, con chevron.
///
/// Arnés de Jornada con sesión de dueño y un pago de
/// hoy sembrado en el espejo para que la Zona 1 pinte
/// el módulo. El toque va sobre el RÓTULO «Cobrado
/// hoy»: en la base no navegaba (cazador); con la
/// corrección abre el Dashboard.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/dashboard.dart';

import 'jornada_ayudas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
  });

  testWidgets(
      'M1-06: tocar el rótulo «Cobrado hoy» (no solo la '
      'cifra) abre el Dashboard; la tarjeta lleva '
      'chevron', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    final hoy = hoyHabanaIso();
    final d = await LocalDb.instance.db;
    await d.insert('pagos', {
      'id': 9001,
      'data': jsonEncode({
        'id': 9001,
        'cliente_id': 42,
        'fecha': hoy,
        'monto': 2000,
        'metodo': 'efectivo',
        'telegram_user_id': 735772141,
        'registrado_por': 'Jc',
        'entregado': 1,
      }),
      'sync_seq': 99901,
      'fecha': hoy,
      'cliente_id': 42,
      'telegram_user_id': 735772141,
      'metodo': 'efectivo',
    });
    await jornadaMontarHome(tester);

    final tarjeta = find.byKey(const ValueKey('hoy-dinero'));
    await jornadaEsperar(tester, tarjeta);
    expect(tarjeta, findsOneWidget,
        reason: 'la Zona 1 pintó el módulo de cobrado');
    expect(
        find.descendant(
            of: tarjeta,
            matching: find.byIcon(Icons.chevron_right_rounded)),
        findsOneWidget,
        reason: 'la puerta se anuncia con chevron, como '
            'su hermana «Por recoger»');

    await tester.tap(find.text('Cobrado hoy'));
    await jornadaDrenar(tester, vueltas: 8);
    expect(find.byType(DashboardScreen), findsOneWidget,
        reason: 'en la base el rótulo no era tocable: '
            'solo los dígitos llevaban al Dashboard');
    expect(tester.takeException(), isNull);
    await jornadaCerrarCascara(tester);
  });
}
