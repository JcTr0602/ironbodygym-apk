/// 1.50 (BB-5) — test de widget a 384 dp (el ancho del
/// teléfono de Jc): las piezas de layout de la oleada
/// (franja de error de Pagaron, esqueleto inicial de la
/// Cola) no desbordan a ese ancho.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

void main() {
  testWidgets('franja de error + esqueleto a 384 dp sin desborde',
      (tester) async {
    tester.view.physicalSize = const Size(384, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: AvisoEstado(
                  key: const ValueKey('pagaron-franja-error'),
                  tipo: TipoAviso.error,
                  texto: 'No se pudo actualizar la lista',
                  detalle:
                      'Estás viendo los datos anteriores, no los de ahora.',
                  acciones: [
                    TextButton(
                      onPressed: () {},
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              ),
              const Expanded(child: SkeletonLista(items: 3)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('pagaron-franja-error')),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
