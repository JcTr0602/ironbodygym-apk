// 1.50 · A6b-27 — el botón «Abrir WhatsApp» del diálogo del
// regalo va por BotonPrimario.accion: la guarda de vuelo del
// botón impide la reentrada por doble toque.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/ui/ficha.dart').readAsStringSync();
  final ini = src.indexOf('class _DialogoWhatsAppRegaloState');
  final f = src.substring(ini, src.indexOf('class _DialogoNotasCliente', ini));

  test('«Abrir WhatsApp» usa accion (guarda de vuelo), no onPressed', () {
    final iBoton = f.indexOf("texto: 'Abrir WhatsApp'");
    final boton = f.substring(iBoton, iBoton + 400);
    expect(boton, contains('accion: () async {'));
    expect(boton, isNot(contains('onPressed: () async {')));
  });
}
