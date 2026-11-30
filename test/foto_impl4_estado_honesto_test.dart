/// FOTO-IMPL-4 (adjudicación del frente Fotos, §2 · Neon D4):
/// estado intermedio honesto.
///
/// - Cola: display completada + op 'foto' SIN confirmar ⇒
///   el estado conjunto es 'confirmando', NO 'subida'
///   (displayVinculada es un hecho local: bytes arriba + op
///   encolada). Solo con la op 'aplicada' se lee 'subida'.
/// - La proyección de FotosColaService.estadoConfirmacionFoto
///   distingue los 4 estados desde la BD real: en_cola,
///   subiendo, confirmando y error; y devuelve null cuando
///   la op consta aplicada (confirmada).
/// - Listas: el avatar lleva microindicador sin texto
///   mientras falte la confirmación, y punto ROJO en error.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/fotos_cola.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/tiempo.dart';
import 'package:ironbody_gym/ui/cola.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> _variante(String tipo, String estado) => {
      'op_uuid': 'op-impl4',
      'tipo': tipo,
      'estado': estado,
      'cliente_id': 42,
      'intentos': 0,
      'forzar_qos': 0,
      'creado_en': '2026-11-26T10:00:00-04:00',
    };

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

/// G-INT-02: foto LEGADA monovariante — solo la 'original',
/// sin fila 'display' — con su op determinista en [estadoOp].
Future<void> _sembrarLegada(Database db, String estadoOp) async {
  await db.insert('fotos_cola', {
    'op_uuid': 'op-legada',
    'tipo': 'original',
    'cliente_id': 42,
    'ruta_local': '/tmp/op-legada-original.webp',
    'estado': 'completada',
    'intentos': 0,
    'creado_en': isoHabana(ahoraHabana()),
    'actualizado_en': isoHabana(ahoraHabana()),
  });
  await db.insert('ops_queue', {
    'op_uuid':
        FotosColaService.opFotoDeterminista('op-legada', 'original'),
    'tipo': 'foto',
    'payload': '{}',
    'estado': estadoOp,
    'creada_ts': isoHabana(ahoraHabana()),
  });
}

Future<void> _sembrarFoto(Database db, String estadoDisplay,
    {String? estadoOp}) async {
  await db.insert('fotos_cola', {
    'op_uuid': 'op-impl4',
    'tipo': 'display',
    'cliente_id': 42,
    'ruta_local': '/tmp/op-impl4-display.webp',
    'estado': estadoDisplay,
    'intentos': 0,
    'creado_en': isoHabana(ahoraHabana()),
    'actualizado_en': isoHabana(ahoraHabana()),
  });
  if (estadoOp != null) {
    await db.insert('ops_queue', {
      'op_uuid':
          FotosColaService.opFotoDeterminista('op-impl4', 'display'),
      'tipo': 'foto',
      'payload': '{}',
      'estado': estadoOp,
      'creada_ts': isoHabana(ahoraHabana()),
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Cola · estadoConjunto honesto', () {
    test('display completada + op sin confirmar ⇒ '
        'CONFIRMANDO, no «subida»', () {
      final g = GrupoFotoCola('op-impl4', [
        _variante('display', 'completada'),
      ]);
      expect(g.displayVinculada, isTrue);
      expect(g.estadoConjunto, 'confirmando',
          reason: 'la vinculación es un hecho local; sin la '
              'op aplicada la Cola no puede decir «subida»');
    });

    test('display completada + op aplicada ⇒ SUBIDA', () {
      final g = GrupoFotoCola('op-impl4', [
        _variante('display', 'completada'),
      ], confirmadaEnServidor: true);
      expect(g.estadoConjunto, 'subida');
    });

    test('los demás estados no cambian: pendiente, '
        'subiendo y error mandan como siempre', () {
      expect(
          GrupoFotoCola('op-impl4', [_variante('display', 'pendiente')])
              .estadoConjunto,
          'pendiente');
      expect(
          GrupoFotoCola('op-impl4', [_variante('display', 'subiendo')])
              .estadoConjunto,
          'subiendo');
      expect(
          GrupoFotoCola('op-impl4', [
            _variante('display', 'completada'),
            _variante('original', 'error'),
          ], confirmadaEnServidor: true)
              .estadoConjunto,
          'error',
          reason: 'el error manda incluso sobre la subida '
              'confirmada');
    });
  });

  group('proyección desde BD · estadoConfirmacionFoto', () {
    test('en_cola: la display espera su turno', () async {
      final db = await _preparar();
      await _sembrarFoto(db, 'pendiente');
      expect(
          await FotosColaService.instance
              .estadoConfirmacionFoto('op-impl4'),
          'en_cola');
    });

    test('subiendo: la display está en vuelo', () async {
      final db = await _preparar();
      await _sembrarFoto(db, 'subiendo');
      expect(
          await FotosColaService.instance
              .estadoConfirmacionFoto('op-impl4'),
          'subiendo');
    });

    test('confirmando: display completada y op aún no '
        'aplicada (enviada)', () async {
      final db = await _preparar();
      await _sembrarFoto(db, 'completada', estadoOp: 'enviada');
      expect(
          await FotosColaService.instance
              .estadoConfirmacionFoto('op-impl4'),
          'confirmando');
    });

    test('confirmada: op aplicada ⇒ null (la etiqueta '
        'desaparece)', () async {
      final db = await _preparar();
      await _sembrarFoto(db, 'completada', estadoOp: 'aplicada');
      expect(
          await FotosColaService.instance
              .estadoConfirmacionFoto('op-impl4'),
          isNull);
      expect(
          await FotosColaService.instance
              .fotosConfirmadasEnServidor(['op-impl4']),
          {'op-impl4'});
    });

    test('error: la display cayó en error', () async {
      final db = await _preparar();
      await _sembrarFoto(db, 'error');
      expect(
          await FotosColaService.instance
              .estadoConfirmacionFoto('op-impl4'),
          'error');
    });

    test('G-INT-02 · op RECHAZADA: estado propio '
        '«sin_vinculo», no un «confirmando» eterno', () async {
      final db = await _preparar();
      await _sembrarFoto(db, 'completada', estadoOp: 'rechazada');
      expect(
          await FotosColaService.instance
              .estadoConfirmacionFoto('op-impl4'),
          'sin_vinculo');
    });

    test('G-INT-02 · op en NECESITA_REVISION: también '
        '«sin_vinculo» (desenlace terminal)', () async {
      final db = await _preparar();
      await _sembrarFoto(db, 'completada',
          estadoOp: 'necesita_revision');
      expect(
          await FotosColaService.instance
              .estadoConfirmacionFoto('op-impl4'),
          'sin_vinculo');
    });

    test('G-INT-02 · legada monovariante aplicada: la '
        'confirmación se resuelve por su variante real '
        '(original), no por una display inexistente',
        () async {
      final db = await _preparar();
      await _sembrarLegada(db, 'aplicada');
      expect(
          await FotosColaService.instance
              .estadoConfirmacionFoto('op-legada'),
          isNull,
          reason: 'confirmada: su op de vinculación (la de '
              'la original) consta aplicada');
      expect(
          await FotosColaService.instance
              .fotosConfirmadasEnServidor(['op-legada']),
          {'op-legada'},
          reason: 'el lote consulta la variante vinculante '
              'real, sin hardcodear display');
    });
  });

  group('G-INT-02 · Cola · legada monovariante', () {
    test('original completada + confirmada ⇒ SUBIDA '
        '(antes: «pendiente» para siempre)', () {
      final g = GrupoFotoCola('op-legada', [
        _variante('original', 'completada'),
      ], confirmadaEnServidor: true);
      expect(g.displayVinculada, isFalse);
      expect(g.legadaVinculada, isTrue);
      expect(g.estadoConjunto, 'subida');
    });

    test('original completada sin confirmar ⇒ '
        'CONFIRMANDO', () {
      final g = GrupoFotoCola('op-legada', [
        _variante('original', 'completada'),
      ]);
      expect(g.estadoConjunto, 'confirmando');
    });

    test('con fila display presente, la legada no se '
        'activa: manda la regla de siempre', () {
      final g = GrupoFotoCola('op-impl4', [
        _variante('display', 'pendiente'),
        _variante('original', 'completada'),
      ], confirmadaEnServidor: true);
      expect(g.legadaVinculada, isFalse);
      expect(g.estadoConjunto, 'pendiente');
    });
  });

  group('listas · microindicador del avatar', () {
    Widget avatar(String? estado) => MaterialApp(
          home: Scaffold(
            body: AvatarCliente(
              nombre: 'Ana Pérez',
              estadoFoto: estado,
            ),
          ),
        );

    bool hayPunto(Color color) {
      final finder = find.byWidgetPredicate((w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).shape == BoxShape.circle &&
          (w.decoration as BoxDecoration).color == color);
      return finder.evaluate().isNotEmpty;
    }

    testWidgets('sin estado (confirmada): avatar limpio',
        (tester) async {
      await tester.pumpWidget(avatar(null));
      expect(hayPunto(AppColores.error), isFalse);
      expect(hayPunto(AppColores.alerta), isFalse);
    });

    testWidgets('en curso: punto ámbar sin texto',
        (tester) async {
      await tester.pumpWidget(avatar('confirmando'));
      expect(hayPunto(AppColores.alerta), isTrue);
      expect(hayPunto(AppColores.error), isFalse);
    });

    testWidgets('error: punto ROJO', (tester) async {
      await tester.pumpWidget(avatar('error'));
      expect(hayPunto(AppColores.error), isTrue);
    });
  });
}
