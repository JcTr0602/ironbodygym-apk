/// ANUNCIOS P-02 — Retirar/Reactivar conserva el anuncio
/// entero (adjudicación AN-01, ALTA): _datosDe pasa el
/// filtro por versión, la ventana ilegible bloquea el
/// alternado con aviso, y tras alternar se persiste la
/// copia local del panel.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/anuncios_admin.dart';
import 'package:ironbody_gym/ui/panel_anuncios.dart';

import 'anuncios_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(prepararSupabaseAnuncios);

  testWidgets('P-02 · retirar conserva modo y versión del filtro',
      (tester) async {
    DatosAnuncio? capturado;
    Map<String, dynamic>? copiaPersistida;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (j) async => copiaPersistida = j,
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [
            filaAnuncio(versionModo: 'menor', version: '1.0'),
          ],
        },
        guardarAnuncio: (d) async {
          capturado = d;
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Retirar').evaluate().isNotEmpty);
    await tester.tap(find.text('Retirar'));
    await asentarHastaAnuncios(tester, () => capturado != null);
    expect(capturado!.audienciaVersionModo, 'menor');
    expect(capturado!.audienciaVersion, '1.0');
    expect(capturado!.activo, isFalse);
    // La copia local persistida refleja el nuevo estado.
    await asentarHastaAnuncios(tester, () => copiaPersistida != null);
    final lista = parseAnunciosAdmin(copiaPersistida);
    expect(lista.single.activo, isFalse);
    expect(lista.single.audienciaVersionModo, 'menor');
  });

  testWidgets('P-02 · ventana ilegible bloquea el alternado con aviso',
      (tester) async {
    var guardarLlamado = false;
    await fijarSesionDuenoAnuncios(tester);
    await tester.pumpWidget(MaterialApp(
      home: PanelAnunciosScreen(
        leerCopia: () async => null,
        guardarCopia: (_) async {},
        cargarAnuncios: () async => {
          'ok': true,
          'anuncios': [filaAnuncio(hasta: 'no-es-fecha')],
        },
        guardarAnuncio: (d) async {
          guardarLlamado = true;
          return const {'ok': true};
        },
        borrarAnuncio: (_) async => const {'ok': true},
        buscarClientes: () async => const [],
      ),
    ));
    await asentarHastaAnuncios(
        tester, () => find.text('Retirar').evaluate().isNotEmpty);
    await tester.tap(find.text('Retirar'));
    await asentarHastaAnuncios(tester,
        () => find.textContaining('edítalo para corregirla').evaluate().isNotEmpty);
    expect(guardarLlamado, isFalse);
    expect(find.textContaining('fecha no válida'), findsWidgets);
  });
}
