/// P-GES-91 (Gestión 1.48): el kit no afirma lo que no es —
/// la coma de moneda se normaliza en el controlador y una
/// barra con acción se protege durante TODA su ventana
/// anunciada frente a avisos automáticos.
/// P-GES-92: cada esqueleto de pantalla monta UN solo
/// GrupoEsqueleto raíz (un solo pulso por pantalla).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

void main() {
  group('P-GES-91 · FormateadorMoneda normaliza la coma', () {
    const fmt = FormateadorMoneda();

    test('la coma tecleada queda como punto en el controlador', () {
      final r = fmt.formatEditUpdate(
        const TextEditingValue(text: '12'),
        const TextEditingValue(text: '12,5'),
      );
      expect(r.text, '12.5');
    });

    test('el punto se conserva y la basura se rechaza', () {
      expect(
        fmt
            .formatEditUpdate(
              const TextEditingValue(text: '12'),
              const TextEditingValue(text: '12.5'),
            )
            .text,
        '12.5',
      );
      expect(
        fmt
            .formatEditUpdate(
              const TextEditingValue(text: '12'),
              const TextEditingValue(text: '12a'),
            )
            .text,
        '12',
      );
    });
  });

  group('P-GES-91 · protección de la barra con acción', () {
    test('a los 4 s, un aviso automático NO pisa una barra con '
        'acción de 8 s anunciados', () {
      expect(
        avisoEntranteSeDescarta(
          activaEsCritica: true,
          antiguedadActiva: const Duration(seconds: 4),
          entranteEsCritica: false,
          origenEntrante: OrigenAviso.automatico,
          activaConAccion: true,
          ventanaActiva: const Duration(seconds: 8),
        ),
        isTrue,
      );
    });

    test('a los 9 s la ventana anunciada ya venció: el automático pasa',
        () {
      expect(
        avisoEntranteSeDescarta(
          activaEsCritica: true,
          antiguedadActiva: const Duration(seconds: 9),
          entranteEsCritica: false,
          origenEntrante: OrigenAviso.automatico,
          activaConAccion: true,
          ventanaActiva: const Duration(seconds: 8),
        ),
        isFalse,
      );
    });

    test('sin acción, la protección sigue siendo la de 3 s de siempre', () {
      expect(
        avisoEntranteSeDescarta(
          activaEsCritica: true,
          antiguedadActiva: const Duration(seconds: 4),
          entranteEsCritica: false,
          origenEntrante: OrigenAviso.automatico,
        ),
        isFalse,
      );
    });
  });

  group('P-GES-92 · un solo pulso por pantalla', () {
    testWidgets('SkeletonServicios monta un único GrupoEsqueleto raíz',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SkeletonServicios()),
      ));
      expect(find.byType(GrupoEsqueleto), findsOneWidget);
    });

    testWidgets('SkeletonArqueo monta un único GrupoEsqueleto raíz',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SkeletonArqueo()),
      ));
      expect(find.byType(GrupoEsqueleto), findsOneWidget);
    });

    testWidgets('SkeletonSeccion (dentro de otra lista) no anida viewport '
        'y comparte el pulso', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: GrupoEsqueleto(
            child: SingleChildScrollView(child: SkeletonSeccion()),
          ),
        ),
      ));
      expect(find.byType(GrupoEsqueleto), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
