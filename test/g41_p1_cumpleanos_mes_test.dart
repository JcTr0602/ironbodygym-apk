/// 1.41 (pieza 1): selector de mes en Cumpleaños — la lista
/// del mes sale de cumpleanosDelMesAnio(mes, anio), que
/// compone como la de siempre pero para el calendario
/// ELEGIDO: otro mes trae a los suyos (con la edad que
/// cumplen ESE año), un mes pasado entero sale «ya pasó»,
/// uno futuro sale sin pasar, y el 29-feb se celebra el
/// 1-mar en año no bisiesto también fuera del mes actual.
/// El mes en curso es idéntico a cumpleanosDelMes().
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/negocio.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

({int mes, int anio}) _desplazar(int mes, int anio, int delta) {
  var m = mes + delta;
  var a = anio;
  while (m < 1) {
    m += 12;
    a--;
  }
  while (m > 12) {
    m -= 12;
    a++;
  }
  return (mes: m, anio: a);
}

String _iso(int anio, int mes, int dia) =>
    '$anio-${mes.toString().padLeft(2, '0')}-'
    '${dia.toString().padLeft(2, '0')}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  LocalDb.nombreArchivoDbForzado = 'test_g41_p1.db';

  final hoy = ahoraHabana();
  final sig = _desplazar(hoy.month, hoy.year, 1);
  final ant = _desplazar(hoy.month, hoy.year, -1);
  // Un año no bisiesto fijo para la regla 29-feb → 1-mar.
  const anioNoBisiesto = 2027;
  const anioBisiesto = 2028;

  setUp(() async {
    final dir = await getDatabasesPath();
    for (final suf in ['', '-wal', '-shm']) {
      try {
        await File(p.join(dir, 'test_g41_p1.db$suf')).delete();
      } catch (_) {}
    }
    await LocalDb.resetParaTest();
    await LocalDb.instance.db;
    final db = LocalDb.instance;
    // Cliente del mes SIGUIENTE (día 15, nacido en 1990).
    await db.upsertMirror('clientes', 11, {
      'id': 11,
      'nombre': 'Del Mes Siguiente',
      'estado': 'activo',
      'fecha_nacimiento': _iso(1990, sig.mes, 15),
      'protegido': 0,
      'pagado_hasta': '2027-01-01',
    }, 111);
    // Cliente del mes ANTERIOR (día 10, nacido en 1985).
    await db.upsertMirror('clientes', 12, {
      'id': 12,
      'nombre': 'Del Mes Anterior',
      'estado': 'activo',
      'fecha_nacimiento': _iso(1985, ant.mes, 10),
      'protegido': 0,
      'pagado_hasta': '2027-01-01',
    }, 112);
    // Nacido un 29 de febrero.
    await db.upsertMirror('clientes', 13, {
      'id': 13,
      'nombre': 'Bisiesto',
      'estado': 'activo',
      'fecha_nacimiento': '2000-02-29',
      'protegido': 0,
      'pagado_hasta': '2027-01-01',
    }, 113);
  });

  test('otro mes trae a los suyos, con la edad de ESE año y '
      'sin «ya pasó» si el mes es futuro', () async {
    final r = await cumpleanosDelMesAnio(mes: sig.mes, anio: sig.anio);
    final ids = [for (final c in r) (c['id'] as num).toInt()];
    expect(ids, contains(11));
    expect(ids, isNot(contains(12)));
    final fila = r.firstWhere((c) => c['id'] == 11);
    expect(fila['_dia'], 15);
    expect(fila['_cumple'], sig.anio - 1990);
    expect(fila['_paso'], isFalse);
    expect(fila['_fecha_cumple'],
        '15/${sig.mes.toString().padLeft(2, '0')}');
  });

  test('un mes pasado entero sale con «ya pasó» en todos',
      () async {
    final r = await cumpleanosDelMesAnio(mes: ant.mes, anio: ant.anio);
    final fila = r.firstWhere((c) => c['id'] == 12);
    expect(fila['_paso'], isTrue);
    expect(fila['_cumple'], ant.anio - 1985);
  });

  test('29-feb: en año no bisiesto celebra el 1 de marzo '
      '(y no sale en febrero); en bisiesto, el 29', () async {
    final feb27 = await cumpleanosDelMesAnio(mes: 2, anio: anioNoBisiesto);
    expect([for (final c in feb27) c['id']], isNot(contains(13)));
    final mar27 = await cumpleanosDelMesAnio(mes: 3, anio: anioNoBisiesto);
    final filaMar = mar27.firstWhere((c) => c['id'] == 13);
    expect(filaMar['_dia'], 1);
    expect(filaMar['_cumple'], anioNoBisiesto - 2000);
    final feb28 = await cumpleanosDelMesAnio(mes: 2, anio: anioBisiesto);
    final filaFeb = feb28.firstWhere((c) => c['id'] == 13);
    expect(filaFeb['_dia'], 29);
  });

  test('el mes en curso por la vía nueva = cumpleanosDelMes()',
      () async {
    final a = await cumpleanosDelMes();
    final b = await cumpleanosDelMesAnio(mes: hoy.month, anio: hoy.year);
    expect([for (final c in b) c['id']], [for (final c in a) c['id']]);
    for (var i = 0; i < a.length; i++) {
      expect(b[i]['_dia'], a[i]['_dia']);
      expect(b[i]['_paso'], a[i]['_paso']);
      expect(b[i]['_cumple'], a[i]['_cumple']);
    }
  });
}
