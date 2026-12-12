// 1.50 · A6b-19 — SeccionCongelacionFicha implementa
// didUpdateWidget: al cambiar clienteId resetea su estado y
// recarga, con guarda de generación para respuestas viejas.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha_congelacion.dart').readAsStringSync();

  test('hay didUpdateWidget con reset completo al cambiar el cliente', () {
    expect(src, contains('void didUpdateWidget(SeccionCongelacionFicha oldWidget)'));
    expect(src, contains('oldWidget.clienteId != widget.clienteId'));
    expect(src, contains('_aprobada = null;'));
    expect(src, contains('_pendiente = null;'));
  });

  test('la carga captura generación y descarta respuestas viejas', () {
    expect(src, contains('final gen = ++_cargaGen;'));
    expect(src, contains('bool vigente()'));
    expect(src, contains('if (!vigente()) return;'));
  });
}
