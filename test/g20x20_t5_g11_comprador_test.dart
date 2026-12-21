// 20×20 · Tramo 5 · Grupo 11 (comprador-y-responsable):
// las guardas viven en las hojas de venta de Servicios y
// Suplementos, sin superficie pura nueva: pines de
// contrato, como los grupos 4, 7 y 10.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String src(String ruta) => File(ruta).readAsStringSync();

void main() {
  final servicios = src('lib/ui/servicios.dart');
  final venta = src('lib/ui/venta_suplemento.dart');
  final detalle = src('lib/ui/detalle_suplemento.dart');

  test('m056b-02: la Casa en cola se excluye con el criterio tolerante',
      () {
    expect(servicios.contains("if (esCasaTolerante(p['casa'])) continue;"),
        isTrue);
  });

  test('m062b-02/h6-05/m075a-07: el responsable solo sigue si seguía',
      () {
    expect(
        servicios
            .contains('final seguiaAlVendedor =\n                            responsableSel == vendedorSel;') ||
            servicios.contains('seguiaAlVendedor'),
        isTrue);
    expect(servicios.contains('responsableSel == vendedorSel;'), isTrue);
  });

  test('m062b-01/h6-01: al marcar Casa, vendedor = titular del pomo',
      () {
    // El literal perdió el «!» cuando el análisis de
    // flujo promovió titularPomoTid a no-nulo en la
    // rama (tramo 5, grupos 12-14): la asignación al
    // marcar Casa es la misma.
    expect(servicios.contains('vendedorSel = titularPomoTid;'), isTrue);
  });

  test('m062aa-02/m074ba-03: la Casa va plegada en ambas ventas', () {
    final casas = 'Consumo Casa (para el dueño) · marcado'
        .allMatches(servicios)
        .length;
    expect(casas, greaterThanOrEqualTo(2));
  });

  test('m062ab-01: sin decisión posible no hay selector de titular',
      () {
    expect(
        servicios.contains(
            'titularPomoTid != null &&\n                    titularPomoTid != _miTid'),
        isTrue);
  });

  test('m063-02: el resumen Casa de la múltiple dice cantidad y reparto',
      () {
    expect(
        servicios.contains("'\$n dosis (\$m con agua · \${n - m} sin agua)'"),
        isTrue);
  });

  test('m073-01/02: la revisión nombra responsable y subtítulo', () {
    expect(servicios.contains("'Efectivo lo entrega',"), isTrue);
    expect(
        servicios.contains('subtituloClienteVenta(cliente!)'), isTrue);
  });

  test('m073-06/m075a-01: el método se recorta contra los activos',
      () {
    expect(
        servicios.contains(
            '!metodosActivos.contains(metodo)) {\n      metodo = metodosActivos.first;'),
        isTrue);
  });

  test('m033-04: la validación async solo juzga su id', () {
    expect(venta.contains('final idValidado = _clienteId;'), isTrue);
    expect(venta.contains('_clienteId != idValidado'), isTrue);
  });

  test('m038a-03: el fiado se apaga también al inscribir nuevo', () {
    expect(
        venta.contains(
            "_tipoComprador = 'inscribir_nuevo';\n            // 20×20 T5 · m038a-03"),
        isTrue);
  });

  test('m032a-01: id y nombre iniciales son una pareja', () {
    expect(
        detalle.contains(
            '_clienteNombre = widget.clienteInicialId == null'),
        isTrue);
  });
}
