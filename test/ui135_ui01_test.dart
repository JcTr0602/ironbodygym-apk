/// 1.35 (UI-01): el fundido al cambiar de pilar/segmento
/// anima la entrada sin remontar el hijo y respeta
/// «reducir movimiento».
///
/// 1.45 (§G/PAN-1): el mecanismo cambió a la forma de las
/// hermanas — ya no hay un Opacity sobre el hijo; una
/// CORTINA del color de fondo vela la pantalla un
/// instante (opacidadCortina) mientras el contenido
/// cambia debajo. El contrato se verifica sobre el velo:
/// a mitad del corte el velo está presente con alfa
/// parcial; en reposo no hay velo; con «reducir
/// movimiento» nunca lo hay.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/ui/primitivas.dart';

class _HijoConEstado extends StatefulWidget {
  const _HijoConEstado();
  @override
  State<_HijoConEstado> createState() => _HijoConEstadoState();
}

class _HijoConEstadoState extends State<_HijoConEstado> {
  int toques = 0;
  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => setState(() => toques++),
      child: Text('toques=$toques'),
    );
  }
}

Widget _envoltura(int indice, {bool reducir = false}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reducir),
      child: FundidoAlCambiar(
        indice: indice,
        child: IndexedStack(
          index: indice,
          children: const [
            _HijoConEstado(),
            Center(child: Text('otro')),
          ],
        ),
      ),
    ),
  );
}

/// El velo de la cortina: el ColoredBox que
/// FundidoAlCambiar pinta sobre el hijo mientras dura el
/// corte (en reposo no se pinta ninguno).
Finder _velo() => find.descendant(
    of: find.byType(FundidoAlCambiar),
    matching: find.byType(ColoredBox));

void main() {
  testWidgets('al cambiar el índice, la entrada se funde '
      'y el estado del hijo sobrevive', (t) async {
    await t.pumpWidget(_envoltura(0));
    await t.tap(find.text('toques=0'));
    await t.pump();
    expect(find.text('toques=1'), findsOneWidget);

    await t.pumpWidget(_envoltura(1));
    // A mitad del corte el velo está presente, con un
    // alfa parcial (ni invisible ni el máximo de 0,30
    // del tema claro).
    await t.pump(const Duration(milliseconds: 60));
    final velos = t.widgetList<ColoredBox>(_velo());
    expect(velos, isNotEmpty,
        reason: 'a mitad del corte la cortina vela la '
            'pantalla');
    expect(velos.first.color.a, greaterThan(0));
    expect(velos.first.color.a, lessThan(0.30));
    // Al terminar (240 ms, token cortePestana) el velo
    // desaparece y el envoltorio queda en reposo.
    await t.pump(const Duration(milliseconds: 300));
    expect(_velo(), findsNothing);

    // Volver al pilar 0: el estado del hijo sigue ahí.
    await t.pumpWidget(_envoltura(0));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('toques=1'), findsOneWidget);
  });

  testWidgets('con «reducir movimiento» el cambio es '
      'instantáneo, sin fundido', (t) async {
    await t.pumpWidget(_envoltura(0, reducir: true));
    await t.pumpWidget(_envoltura(1, reducir: true));
    await t.pump();
    expect(_velo(), findsNothing,
        reason: 'con reducir movimiento no hay cortina');
    expect(find.text('otro'), findsOneWidget);
  });

  testWidgets('sin cambio de índice no hay animación',
      (t) async {
    await t.pumpWidget(_envoltura(0));
    await t.pumpWidget(_envoltura(0));
    await t.pump(const Duration(milliseconds: 60));
    expect(_velo(), findsNothing);
  });
}
