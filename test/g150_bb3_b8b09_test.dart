// 1.50 B8b-09: «Mi perfil» y «Respaldo» del menú aterrizan
// en su sección de Ajustes (seccionInicial con foco por
// tramos) y «Reintentar la sincronización» reintenta de
// verdad (SyncEngine.run), no solo navega a la cola.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('perfil y respaldo llevan foco; reintentar ejecuta el motor', () {
    final h = File('lib/ui/home.dart').readAsStringSync();
    expect(h, contains("AjustesScreen(seccionInicial: 'perfil')"));
    expect(h, contains("AjustesScreen(seccionInicial: 'respaldo')"));
    final i = h.indexOf("'sync-fallo' => _filaDetalleSalud(");
    final tramo = h.substring(i, i + 900);
    expect(tramo, contains("accion: 'Reintentar la sincronización',"));
    expect(tramo, contains('SyncEngine.instance.run(forzar: true)'));

    final a = File('lib/ui/ajustes.dart').readAsStringSync();
    expect(a, contains('final String? seccionInicial;'));
    expect(a, contains('_enfocarSeccionInicial()'));
    expect(a, contains('clave: _claveSeccionPerfil'));
    expect(a, contains('clave: _claveSeccionRespaldo'));
    expect(a, contains('controller: _scrollAjustes,'));
  });
}
