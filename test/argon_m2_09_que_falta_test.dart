// ARGÓN M2-09 (MATIZ: real sin foto persistida) — el
// chip «Verificando acceso…» se derivaba de
// !AccesoAppCache.cargado: si la carga FALLABA
// (instalación nueva, sin foto persistida y sin
// conexión), cargado quedaba en false y el spinner se
// quedaba fijo mientras la sección viviera.
//
// Cazador: con la caché vacía y la RPC muerta
// (127.0.0.1:9 del arnés), la verificación TERMINA: el
// chip desaparece. Antes quedaba para siempre.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/acceso_app_cache.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/ficha_que_falta.dart';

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
  });

  testWidgets(
      'M2-09 · la verificación de acceso termina aunque '
      'la carga falle', (tester) async {
    await jornadaPreparar(tester);
    await jornadaSesionDueno(tester);
    AccesoAppCache.instance.limpiar();
    expect(AccesoAppCache.instance.cargado, isFalse);
    jornadaViewport(tester);

    await tester.pumpWidget(MaterialApp(
      theme: AppTema.claro(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SeccionQueFaltaFicha(
            clienteId: 96,
            tieneFoto: true,
            telefonoValido: true,
            ultimaMedicionEn: DateTime.now(),
            puedeGestionarAcceso: true,
            onFoto: () {},
            onTelefono: () {},
            onAcceso: () {},
            onMedicion: () {},
          ),
        ),
      ),
    ));
    await tester.pump();
    await _drenar(tester);

    expect(find.text('Verificando acceso…'), findsNothing,
        reason: 'la carga falló y la verificación debe '
            'terminar igual: el spinner no puede ser el '
            'estado final');
  });
}
