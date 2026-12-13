// 1.50 B2b-02 (CRÍTICA): la hoja de anular pago identifica
// el pago con un resumen inmutable y cancela con «Cancelar».
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = File('lib/ui/ficha.dart').readAsStringSync();

  test('la hoja recibe y pinta el resumen del pago real', () {
    expect(s, contains('required this.resumenPago'));
    expect(s, contains('child: Text(widget.resumenPago,'));
    // El llamador lo compone del pago que se corrige.
    expect(s, contains("resumenPago: '\${fmtMonto(p['monto'])} CUP · '"));
    expect(s, contains("etiquetaMetodoPagoFicha('\${p['metodo'] ?? ''}')"));
  });

  test('cancelar dice «Cancelar» y el deslizador sigue siendo la confirmación',
      () {
    final i = s.indexOf('class _DialogoAnularPagoFichaState');
    final tramo = s.substring(i, i + 3500);
    expect(tramo, contains("child: const Text('Cancelar')"));
    expect(tramo, isNot(contains("child: const Text('No')")));
    expect(tramo, contains('DeslizarConfirmar('));
    expect(tramo,
        contains('habilitado: _motivoCtrl.text.trim().isNotEmpty'));
  });

  test('el resumen va SOBRE el campo del motivo', () {
    final i = s.indexOf('class _DialogoAnularPagoFichaState');
    final tramo = s.substring(i, i + 3500);
    expect(tramo.indexOf('widget.resumenPago'),
        lessThan(tramo.indexOf("labelText: 'Motivo (obligatorio)'")));
  });
}
