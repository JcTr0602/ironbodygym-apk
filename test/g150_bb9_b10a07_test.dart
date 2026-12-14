/// 1.50 (B10a-07, MATIZADA — mitad háptica CONFIRMADA) —
/// el stepper −/+ de CampoCantidad confirma con el
/// tacto cuando la cantidad se mueve; en la cota, el
/// botón nace deshabilitado y nada suena.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/primitivas.dart';

void main() {
  final llamadas = <String>[];

  setUp(() {
    llamadas.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      llamadas.add(call.method);
      return null;
    });
    Tacto.fijarHabilitado(true);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('B10a-07: sumar vibra ligero y la cantidad se mueve',
      (tester) async {
    final ctrl = TextEditingController(text: '2');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CampoCantidad(controller: ctrl, paso: 1, minimo: 0, maximo: 5),
      ),
    ));
    await tester.pump();
    await tester.tap(find.byTooltip('Más'));
    await tester.pump();
    expect(ctrl.text, '3');
    expect(llamadas.where((m) => m.contains('HapticFeedback')).length, 1);
  });

  testWidgets('B10a-07: en la cota máxima el botón está apagado y no suena',
      (tester) async {
    final ctrl = TextEditingController(text: '5');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CampoCantidad(controller: ctrl, paso: 1, minimo: 0, maximo: 5),
      ),
    ));
    await tester.pump();
    final boton = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.add_rounded));
    expect(boton.onPressed, isNull);
    expect(llamadas.where((m) => m.contains('HapticFeedback')), isEmpty);
  });
}
