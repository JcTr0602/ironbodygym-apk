// 1.50 · A6a-24 — _verComprobante: guarda de reentrada y fallo
// distinguido (un error de descarga ya no se anuncia como
// «aún no está disponible»).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('Future<void> _verComprobante(');
  final f = src.substring(ini, src.indexOf('Future<void> _verComprobanteFlujo', ini) + 2500);

  test('hay guarda de reentrada con liberación en finally', () {
    expect(src, contains('bool _verComprobanteEnCurso = false;'));
    expect(f, contains('if (_verComprobanteEnCurso) return;'));
    expect(f, contains('_verComprobanteEnCurso = false;'));
  });

  test('el catch registra y distingue el fallo de la ausencia', () {
    expect(f, contains("AppLog.error('ficha ver comprobante'"));
    expect(f, contains('No se pudo descargar el comprobante'));
    expect(f, contains('aún no está disponible'));
    expect(f, isNot(contains('catch (_) {}')));
  });
}
