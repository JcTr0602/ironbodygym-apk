/// UI136-11 (adjudicación ARGON-136-UI, hallazgo H11):
/// layout de diálogos — compensaciones duplicadas y
/// contenidos sin scroll que desbordan en pantallas bajas
/// o con la escala de letra grande.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _src(String p) => File(p).readAsStringSync();

String _tramo(String s, String marca, int chars) {
  final i = s.indexOf(marca);
  expect(i, greaterThanOrEqualTo(0), reason: 'no aparece $marca');
  final fin = i + chars > s.length ? s.length : i + chars;
  return s.substring(i, fin);
}

void main() {
  test('UI136-11 · el selector de cliente no compensa viewInsets', () {
    final s = _src('lib/ui/servicios.dart');
    final t = _tramo(s, "titulo: 'Cliente del gym'", 1400);
    expect(t.contains('viewInsetsOf'), isFalse,
        reason: 'DialogoApp (AlertDialog) ya acolcha sobre '
            'el teclado; la compensación propia duplicaba');
    // 1.50 (A8b-27, ADJ-150-11): la caja conserva su
    // altura de referencia (380) pero ACOTADA a la
    // ventana disponible (62 %): los 380 fijos
    // desbordaban en pantallas bajas/teclado.
    expect(t.contains('MediaQuery.sizeOf(context).height * 0.62'),
        isTrue,
        reason: 'la altura se acota a la ventana (A8b-27)');
    expect(t.contains('380.0'), isTrue,
        reason: 'la altura de referencia se conserva');
  });

  test('UI136-11 · vender servicio y rellenar pomo ruedan', () {
    // E1-G3: ambos diálogos son hoy DialogoApp y el
    // desplazamiento lo pone ÉL (1.36, 136-282: envuelve
    // el contenido en SingleChildScrollView salvo
    // contenidoSinScroll). El contrato (el contenido
    // rueda en pantallas bajas) se conserva por esa vía.
    final s = _src('lib/ui/servicios.dart');
    final t = _tramo(s, 'class _DialogoVentaServicioState', 16000);
    expect(t.contains('DialogoApp('), isTrue);
    expect(t.contains('contenidoSinScroll: true'), isFalse);
    final a = _src('lib/ui/servicios_admin.dart');
    final t2 = _tramo(a, 'class _DialogoRellenarPomoState', 6500);
    expect(t2.contains('DialogoApp('), isTrue);
    expect(t2.contains('contenidoSinScroll: true'), isFalse);
  });

  test('UI136-11 · PINs masivos: altura acotada, sin shrinkWrap', () {
    final s = _src('lib/ui/control_acceso.dart');
    // Re-fijado (suite 1.39): G6-09 (oleada) extrajo el
    // contenido del diálogo a su propio widget con estado
    // (DialogoResultadosMasivos: ventana segura y limpieza
    // del portapapeles al cerrar); la cota de altura y el
    // scroll real de UI136-11 viven ahora ahí, intactos.
    final t = _tramo(s, 'class DialogoResultadosMasivos', 4000);
    expect(t.contains('ConstrainedBox'), isTrue);
    expect(t.contains('maxHeight: 320'), isTrue);
    expect(t.contains('shrinkWrap: true'), isFalse);
  });

  test('UI136-11 · fotos con error: la lista rueda acotada', () {
    final s = _src('lib/ui/cola.dart');
    // El diálogo _verFallosFotos ya no existe: el detalle
    // de fotos en error vive en el panel «Qué falló» de
    // la propia pantalla (CAMPO-9), y su acotación es la
    // VENTANA de filas (12 + «Ver las restantes»): la
    // expansión no decodifica más que la ventana en un
    // frame. Se fija ese mecanismo vigente.
    expect(s.contains('_verFallosFotos'), isFalse,
        reason: 'el diálogo viejo salió; el detalle es '
            'el panel en pantalla');
    expect(s.contains('_fotosMostrarTodas'), isTrue);
    expect(s.contains('Ver las restantes'), isTrue,
        reason: 'la ventana se abre entera solo a petición');
  });
}
