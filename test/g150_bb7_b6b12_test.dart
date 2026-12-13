/// 1.50 (B6b-12, CONFIRMADA) — las iniciales del avatar
/// van en FittedBox(scaleDown) a 1 línea: no desbordan
/// en ningún tamaño de la escala.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  testWidgets('B6b-12: iniciales acotadas con FittedBox', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: AvatarCliente(nombre: 'Ana Pérez', tamano: TamanoAvatar.s),
      ),
    ));
    expect(find.byType(FittedBox), findsOneWidget);
    final ini = tester.widget<Text>(find.text('AP'));
    expect(ini.maxLines, 1);
  });
}
