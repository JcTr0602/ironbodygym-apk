// ARGÓN M2-13 (MATIZ) — la ficha de acceso bajo caché:
//  a) Historial y Auditoría pintaban «Sin ingresos
//     registrados todavía» / «Sin acciones registradas»
//     con la lista vacía POR NO CARGADA (la caché solo
//     trae el acceso): afirmaban un vacío no verificado.
//     Ahora dicen «sin cargar · necesita conexión».
//  b) El botón «Volver a la ficha del cliente» hacía
//     pop: abierto desde Control de Acceso (su único
//     llamador), volvía a la LISTA. Ahora, sin ficha
//     debajo, dice «Ir a la ficha del cliente» y navega.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha_acceso.dart';

import 'jornada_ayudas.dart';

Future<void> _drenar(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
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

  testWidgets(
      'M2-13 · bajo caché: «sin cargar» en vez de vacío '
      'falso, y el botón va a la ficha', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    // La foto persistida de la caché de accesos con el
    // cliente 97; la RPC está muerta en el arnés
    // (127.0.0.1:9): la pantalla cae a la caché.
    await tester.runAsync(() async {
      await LocalDb.instance.setMeta(
        'acceso_app_cache_v1',
        jsonEncode({
          'verificado_en': '2026-11-23T10:00:00',
          'filas': [
            {
              'cliente_id': 97,
              'nombre': 'Cache M2',
              'telefono': '58112233',
              'activo': true,
              'tiene_sesion': false,
            },
          ],
        }),
      );
      await AccesoAppCache.instance.cargar();
    });
    expect(AccesoAppCache.instance.obtener(97), isNotNull);
    jornadaViewport(tester);

    await tester.pumpWidget(MaterialApp(
      theme: AppTema.claro(),
      home: const FichaAccesoScreen(clienteId: 97),
    ));
    await tester.pump();
    await _drenar(tester);

    // El botón honesto según el origen (sin ficha debajo).
    expect(find.text('Ir a la ficha del cliente'), findsOneWidget);
    expect(find.text('Volver a la ficha del cliente'), findsNothing);

    // Las secciones, al bajar: «sin cargar», no el vacío.
    for (var i = 0;
        i < 15 && find.text('Historial sin cargar').evaluate().isEmpty;
        i++) {
      await tester.drag(
          find.byType(Scrollable).first, const Offset(0, -300));
      await _drenar(tester);
    }
    expect(find.text('Historial sin cargar'), findsOneWidget);
    expect(find.text('Sin ingresos registrados todavía'),
        findsNothing);
    for (var i = 0;
        i < 15 && find.text('Auditoría sin cargar').evaluate().isEmpty;
        i++) {
      await tester.drag(
          find.byType(Scrollable).first, const Offset(0, -300));
      await _drenar(tester);
    }
    expect(find.text('Auditoría sin cargar'), findsOneWidget);
    expect(find.text('Sin acciones registradas'), findsNothing);
  });
}
