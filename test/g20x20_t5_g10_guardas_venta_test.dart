// 20×20 · Tramo 5 · Grupo 10 (guardas-de-la-venta): las
// guardas viven en pantallas y funciones compartidas de UI
// sin superficie pura nueva: se fijan por pines de
// contrato, como los grupos 4 y 7.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String src(String ruta) => File(ruta).readAsStringSync();

void main() {
  final suplementos = src('lib/ui/suplementos.dart');
  final detalle = src('lib/ui/detalle_suplemento.dart');
  final venta = src('lib/ui/venta_suplemento.dart');
  final admin = src('lib/ui/servicios_admin.dart');
  final servDetalle = src('lib/ui/servicios_detalle.dart');

  test('m007a-01: la promo no se despliega antes de cargar', () {
    expect(
        suplementos
            .contains('onTap: _esDueno && _promoCargada'),
        isTrue);
  });

  test('m020-02: apertura única de la venta rápida compartida', () {
    expect(detalle.contains('bool _ventaRapidaEnCurso = false;'),
        isTrue);
    expect(detalle.contains('_ventaRapidaSuplementoReal'), isTrue);
  });

  test('m036-01: la guarda de la venta se sostiene tras registrar',
      () {
    expect(venta.contains('if (!registrada && mounted)'), isTrue);
    expect(
        venta.contains(
            'con el comprobante ya resuelto (enseñado o'),
        isTrue);
  });

  test('m080ba-04: operar se ve — setState y botón apagado', () {
    expect(admin.contains('setState(() => _operando = true);'),
        isTrue);
    expect(admin.contains('onPressed: _operando ? null : _reponerAgua'),
        isTrue);
    expect(admin.contains('onPressed: _operando ? null : _salidaAgua'),
        isTrue);
  });

  test('m085-02: la reversión tiene guarda por venta', () {
    expect(servDetalle.contains('final Set<int> _reversionesEnCurso'),
        isTrue);
    expect(servDetalle.contains('_revertirVentaServicioUIReal'),
        isTrue);
  });

  test('asentadas verificadas: la superficie decidida se conserva',
      () {
    // m011-01/03 (G4-03): el botón de venta del detalle
    // nace apagado con el motivo en su etiqueta.
    expect(
        detalle.contains("'Inactivo — no se puede vender'"), isTrue);
    expect(detalle.contains('vendible && stock > 0'), isTrue);
    // m025b-02: la validación vive en la función compartida.
    expect(
        detalle.contains(
            'estadoStockSuplemento(s) == EstadoStockSuplemento.inactivo'),
        isTrue);
    // m035-02: _confirmar toma _confirmando síncrona.
    expect(venta.contains('if (_confirmando || _guardando) return;'),
        isTrue);
    expect(
        venta.contains('setState(() => _confirmando = true);'),
        isTrue);
  });
}
