// 1.53 · Cura adjudicada del enjambre de sync — D5-4 pieza 2.
//
// El entrenador nunca veía SUS comprobantes fallidos en su
// Cola: `comprobanteVisibleParaActor` devolvía solo
// `esDueno` porque la fila de comprobantes_pago no guardaba
// sello de autor y no había predicado de autor expresable.
//
// La cura: la fila nace con sello (columna creado_por,
// migración v81; lo estampa encolar con el nombre de sesión
// de quien adjuntó el comprobante) y el predicado pasa a ser
// el de las fotos de incidencia — el dueño ve todos, el
// no-dueño solo los de su sello; sin sello no se acredita
// (fail-closed, como antes para las filas viejas).
//
// Los tests nacen contra la conducta vieja: en la 1.52 la
// columna no existe y el predicado ni acepta el actor.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/comprobantes.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _preparar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  LocalDb.nombreArchivoDbForzado = 'test_curas153_d5.db';
  await LocalDb.resetParaTest();
  final dir = await getDatabasesPath();
  for (final suf in ['', '-wal', '-shm']) {
    try {
      await File(p.join(dir, 'test_curas153_d5.db$suf')).delete();
    } catch (_) {}
  }
  await LocalDb.instance.db;
}

void main() {
  test('v81: el esquema limpio trae creado_por en '
      'comprobantes_pago', () async {
    await _preparar();
    final d = await LocalDb.instance.db;
    final cols = await d.rawQuery(
        "SELECT name FROM pragma_table_info('comprobantes_pago')");
    expect(cols.map((c) => c['name']), contains('creado_por'));
    expect(LocalDb.versionActual, 81);
  });

  test('encolar sin sesión: la fila nace y queda SIN sello '
      '(no se inventa un autor)', () async {
    await _preparar();
    final tmp = await Directory.systemTemp.createTemp('comp_d5');
    addTearDown(() async {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    });
    final origen = File('${tmp.path}/captura.jpg');
    await origen.writeAsBytes([1, 2, 3, 4, 5]);
    await ComprobantesService.instance.encolar(
        comprobanteUuid: 'uuid-d5-test',
        rutaOrigen: origen.path,
        baseDir: tmp);
    final fila =
        await ComprobantesService.instance.filaDe('uuid-d5-test');
    expect(fila, isNotNull);
    expect(fila!['creado_por'], isNull,
        reason: 'sin sesión no hay sello: la fila queda no '
            'acreditable y solo la ve el dueño (ASYNC-06)');
    expect(
        comprobanteVisibleParaActor(fila,
            esDueno: false, miActor: 'Duany'),
        isFalse);
    expect(
        comprobanteVisibleParaActor(fila, esDueno: true, miActor: null),
        isTrue);
  });

  test('el filtro de la Cola deja al entrenador SOLO su '
      'comprobante sellado', () async {
    await _preparar();
    final d = await LocalDb.instance.db;
    await d.insert('comprobantes_pago', {
      'comprobante_uuid': 'comp-duany',
      'ruta_local': '/no/existe/duany.jpg',
      'estado': 'error',
      'creado_en': '2026-12-21T08:00:00.000-05:00',
      'creado_por': 'Duany',
    });
    await d.insert('comprobantes_pago', {
      'comprobante_uuid': 'comp-legacy',
      'ruta_local': '/no/existe/legacy.jpg',
      'estado': 'error',
      'creado_en': '2026-12-21T08:05:00.000-05:00',
      // Sin creado_por: fila anterior a la 1.53.
    });
    final enError =
        await ComprobantesService.instance.comprobantesEnError();
    expect(enError, hasLength(2));
    // El MISMO filtro que aplica la Cola para el no-dueño.
    final visibles = enError
        .where((c) => comprobanteVisibleParaActor(c,
            esDueno: false, miActor: 'Duany'))
        .toList();
    expect(visibles.map((c) => c['comprobante_uuid']),
        ['comp-duany'],
        reason: 'con la conducta vieja el filtro dejaba la '
            'lista vacía: ni el suyo se le nombraba');
  });
}
