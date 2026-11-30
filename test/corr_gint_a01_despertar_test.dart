/// CORR-GINT A-1 (G-INT-01, adjudicación del pase Neon de
/// integración de Gestión): el despertar de fotos por
/// confirmación SOLO limpia el diferimiento.
///
/// Antes, despertarFotosDeOp lanzaba procesarCola() sin
/// argumentos desde _aplicarEstadoServidor, puenteando la
/// guarda del FGS, el lock vivo, el corte de manifiesto y
/// la red verificada del paso de drenado de _doPush: la
/// foto competía por red y SQLite con el ciclo que aún no
/// había terminado. Ahora la fila queda reclamable y la
/// drena el cauce guardado normal.
///
/// - Conductual (BD pura): despertar limpia
///   proximo_intento_en, cuenta solo las dormidas de la op
///   y la fila sigue 'pendiente' (nadie la drenó aquí).
/// - Contrato de fuente: el cuerpo de despertarFotosDeOp
///   no invoca procesarCola; el único drenado del motor
///   sigue siendo el paso guardado de _doPush.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _preparar() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  SharedPreferences.setMockInitialValues({});
  final dir = await getDatabasesPath();
  final dbPath = p.join(dir, 'ironbody.db');
  await LocalDb.resetParaTest();
  for (final sufijo in ['', '-wal', '-shm']) {
    try {
      await File('$dbPath$sufijo').delete();
    } catch (_) {}
  }
  await LocalDb.resetParaTest();
  return LocalDb.instance.db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('despertar limpia el diferimiento y NO drena: la '
      'fila queda pendiente y reclamable', () async {
    final db = await _preparar();
    final ahora = isoHabana(ahoraHabana());
    final futuro =
        isoHabana(ahoraHabana().add(const Duration(hours: 2)));
    await db.insert('fotos_cola', {
      'op_uuid': 'gint-a01-op',
      'tipo': 'display',
      'cliente_id': 42,
      'ruta_local': '/tmp/gint-a01-display.webp',
      'estado': 'pendiente',
      'intentos': 1,
      'creado_en': ahora,
      'actualizado_en': ahora,
      'proximo_intento_en': futuro,
    });

    final n = await FotosColaService.instance
        .despertarFotosDeOp('gint-a01-op');
    expect(n, 1);

    // Ni en el acto ni tras una ventana corta: despertar
    // no dispara ningún drenado por su cuenta.
    await Future<void>.delayed(
        const Duration(milliseconds: 300));
    final filas = await db.query('fotos_cola',
        where: 'op_uuid = ?', whereArgs: ['gint-a01-op']);
    expect(filas.single['proximo_intento_en'], isNull,
        reason: 'el diferimiento quedó limpio en el acto');
    expect(filas.single['estado'], 'pendiente',
        reason: 'la fila NO se drenó desde el despertar: '
            'la subirá el paso guardado de _doPush o el FGS');
    expect(filas.single['intentos'], 1,
        reason: 'sin intento de subida espurio');
  });

  test('contrato de fuente: despertarFotosDeOp no invoca '
      'procesarCola', () {
    final fuente = File('lib/fotos_cola.dart').readAsStringSync();
    final i = fuente.indexOf('Future<int> despertarFotosDeOp(');
    expect(i, isNonNegative);
    // El cuerpo llega hasta la siguiente función del
    // servicio (procesarCola, que vive justo debajo).
    final fin = fuente.indexOf('Future<int> procesarCola(', i);
    expect(fin, greaterThan(i));
    // Solo código: las líneas de comentario pueden nombrar
    // procesarCola al explicar el porqué del cambio.
    final cuerpo = fuente
        .substring(i, fin)
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');
    expect(cuerpo.contains('procesarCola('), isFalse,
        reason: 'el drenado vive solo en el paso guardado '
            'de _doPush (guarda FGS, lockVivo, corte, '
            'redYaVerificada)');
    // Y el paso guardado de _doPush sigue intacto.
    final sync = File('lib/sync.dart').readAsStringSync();
    expect(sync.contains('redYaVerificada: true'), isTrue);
    expect(sync.contains('lockVivo: () => !_lockPerdido'), isTrue);
  });
}
