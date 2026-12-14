// ARGÓN M2-15 y M2-16b/c/d — cazadores de CONTRATO DE
// FUENTE para defectos de una línea cuya reproducción
// dinámica es desproporcionada (carrera de dispose con
// el selector de contactos del sistema, doble toque
// dentro de una animación de 200 ms): el contrato fija
// la forma corregida y salta si alguien la revierte.
//
//  M2-15: el sufijo de contactos del diálogo de edición
//    guarda setState con mounted.
//  M2-16b: pestana_progreso — la vía local conserva el
//    registrado_por de la fila y los catch de la RPC
//    usan mensajeErrorAmable (no «la conexión» fija).
//  M2-16c: ficha_acceso_app — el Divider del pie solo
//    existe para el dueño y _generarPinSinAcceso levanta
//    _generandoPin antes de su diálogo.
//  M2-16d: editor_foto — _reset retira el listener antes
//    de volver a añadirlo.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _leer(String ruta) => File(ruta).readAsStringSync();

void main() {
  test('M2-15 · el setState tras elegir de contactos va '
      'guardado por mounted', () {
    final src = _leer('lib/ui/ficha.dart');
    final i = src.indexOf('alElegirDeContactos(context)');
    expect(i, greaterThan(0));
    final ventana = src.substring(i, i + 400);
    expect(ventana, contains('mounted'),
        reason: 'tras el await de contactos, setState '
            'exige la guarda de mounted (M2-15)');
    expect(ventana, contains('setState'));
  });

  test('M2-16b · pestana_progreso: registrado_por real y '
      'errores amables en la RPC', () {
    final src = _leer('lib/ui/pestana_progreso.dart');
    expect(src, contains("'registrado_por': '\${r['registrado_por'] ?? ''}'"),
        reason: 'la vía local conserva el autor de la '
            'fila del espejo');
    expect(src, isNot(contains("'registrado_por': '',")));
    // Los dos catch de la RPC (guardar/eliminar) dicen
    // el error amable, no la conexión fija.
    expect('mensajeErrorAmable(e)'.allMatches(src).length,
        greaterThanOrEqualTo(3),
        reason: 'ops + guardar RPC + eliminar RPC usan '
            'el traductor amable');
    expect(src, isNot(contains('Revisa la conexión')),
        reason: 'ningún catch atribuye todo fallo a la '
            'conexión');
  });

  test('M2-16c · ficha_acceso_app: pie solo del dueño y '
      'bandera antes del diálogo', () {
    final src = _leer('lib/ui/ficha_acceso_app.dart');
    final iDiv = src.indexOf('const Divider(height: 1)');
    expect(iDiv, greaterThan(0));
    final antes = src.substring(iDiv - 500, iDiv);
    expect(antes, contains('if (AuthService().isOwner)'),
        reason: 'el Divider del pie va condicionado al '
            'dueño (el Wrap es solo suyo)');
    final iFn = src.indexOf('Future<void> _generarPinSinAcceso');
    expect(iFn, greaterThan(0),
        reason: 'la definición de _generarPinSinAcceso '
            'debe existir');
    // 1.49 (A6b-10): el protocolo bandera→diálogo se
    // unificó en _confirmarYGenerarPin (una sola vez para
    // las tres puertas); _generarPinSinAcceso delega en
    // él. Se fija la delegación y, en el helper único,
    // que la bandera se levanta ANTES del diálogo.
    final fn = src.substring(iFn, iFn + 1200);
    expect(fn, contains('_confirmarYGenerarPin('));
    final iHelper = src.indexOf('Future<void> _confirmarYGenerarPin');
    expect(iHelper, greaterThan(0));
    final helper = src.substring(iHelper, iHelper + 2600);
    final iBandera = helper.indexOf('_generandoPin = true');
    final iDialogo = helper.indexOf('showDialog');
    expect(iBandera, greaterThan(0));
    expect(iDialogo, greaterThan(iBandera),
        reason: 'la bandera se levanta ANTES del diálogo '
            'de confirmación (patrón D-B1-09)');
  });

  test('M2-16d · editor_foto: _reset retira el listener '
      'antes de añadirlo', () {
    final src = _leer('lib/ui/editor_foto.dart');
    final i = src.indexOf('void _reset()');
    expect(i, greaterThan(0));
    // E1-G3: la ventana crece de 700 a 1400 — el _reset
    // vigente abre con la guarda de «Reducir movimiento»
    // (UI136-07) antes del removeListener (en +826) y el
    // addListener (en +1140); el contrato que se protege
    // (fuera antes de dentro) no cambia.
    final cuerpo = src.substring(i, i + 1400);
    final iRemove = cuerpo.indexOf('removeListener(_aplicarReset)');
    final iAdd = cuerpo.indexOf('addListener(_aplicarReset)');
    expect(iRemove, greaterThan(0));
    expect(iAdd, greaterThan(iRemove),
        reason: 'removeListener precede a addListener: '
            'el doble toque no duplica el registro');
  });
}
