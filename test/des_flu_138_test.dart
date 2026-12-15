/// 1.38 · Auditoría de diseño, zona FLU — costuras de los
/// dos CORREGIDO de la zona:
///
/// - DES-FL-01 (Reglas 2 y 10): «Reportes App Plus» era la
///   única pantalla de la zona con la banda de sync GRANDE;
///   todas las hermanas usan la compacta de una línea.
/// - DES-FL-02 (Regla 5): en Inscribir, los interruptores
///   del dueño («Crear acceso…» y «Cuenta a la Casa»)
///   vivían SUELTOS entre tarjetas; ahora cada uno va
///   delimitado dentro de su Tarjeta, como los bloques
///   vecinos (Información personal, Membresía, Fotografía).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/inscribir.dart';
import 'package:ironbody_gym/ui/reportes_plus.dart';
import 'package:ironbody_gym/ui/widgets.dart';

import 'jornada_ayudas.dart';

Widget _host(Widget pantalla) {
  return MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => pantalla)),
            child: const Text('abrir'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await jornadaSetUpAll();
    await jornadaCargarRoboto();
    // 1.50 (corr-cierre): la familia viva de los estilos
    // AppTexto es Manrope desde B5a-11; sin cargarla, el
    // texto cae a la fuente de reserva del host (glifos
    // anchos) y las filas desbordan en falso — el mismo
    // arreglo que P150-C aplicó a diseno_134_capturas y
    // este cierre a lote135_sl7 (G06-8c).
    final loaderManrope = FontLoader('Manrope');
    for (final f in [
      'Manrope-Regular.ttf',
      'Manrope-Medium.ttf',
      'Manrope-SemiBold.ttf',
      'Manrope-Bold.ttf',
      'Manrope-ExtraBold.ttf',
    ]) {
      final bytes = await File('assets/fonts/$f').readAsBytes();
      loaderManrope.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loaderManrope.load();
  });

  group('1.38 DES-FL · zona FLU', () {
    testWidgets(
        'DES-FL-01: Reportes App Plus pinta la banda de sync '
        'COMPACTA, no la grande', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(_host(const ReportesPlusScreen()));
      await tester.tap(find.text('abrir'));
      await jornadaDrenar(tester);
      final banda = find.byType(SyncBanner);
      expect(banda, findsOneWidget,
          reason: 'la pantalla conserva su banda de sync');
      expect(tester.widget<SyncBanner>(banda).compact, isTrue,
          reason: 'la variante grande era un cartel invasivo '
              'para un estado; la zona usa la compacta');
      await jornadaCerrarCascara(tester);
    });

    testWidgets(
        'DES-FL-02: los interruptores del dueño en Inscribir '
        'van dentro de una Tarjeta delimitada', (tester) async {
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      jornadaViewport(tester);
      await tester.pumpWidget(_host(const InscribirScreen()));
      await tester.tap(find.text('abrir'));
      await jornadaDrenar(tester);
      await jornadaEsperar(tester, find.text('Guardar inscripción'));

      for (final titulo in [
        'Crear acceso a la app de clientes',
        'Cuenta a la Casa',
      ]) {
        // La lista es perezosa: el interruptor solo existe
        // en el árbol cuando entra en pantalla.
        await tester.scrollUntilVisible(find.text(titulo).first, 200,
            scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        final interruptor = find.ancestor(
          of: find.text(titulo),
          matching: find.byType(SwitchListTile),
        );
        expect(interruptor, findsOneWidget,
            reason: 'el interruptor «$titulo» sigue presente');
        expect(
          find.ancestor(
              of: interruptor, matching: find.byType(Tarjeta)),
          findsOneWidget,
          reason: '«$titulo» ya no vive suelto entre tarjetas: '
              'va delimitado en la suya (Regla 5)',
        );
      }
      await jornadaCerrarCascara(tester);
    });
  });
}
