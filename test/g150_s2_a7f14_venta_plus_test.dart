// 1.50 A7f-14: tercer estado «Sin verificar» de la puerta Plus.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/indice_secciones.dart';

void main() {
  test('fallo de lectura: «Sin verificar», no el detalle fijo ni vacío',
      () {
    expect(
        detalleVentaPlusIndice(estadoVivo: null, sinVerificar: true),
        'Sin verificar');
    expect(
        detalleVentaPlusIndice(
            estadoVivo: 'Venta activada', sinVerificar: true),
        'Sin verificar');
  });
  test('sin fallo: el estado vivo; cargando: sin detalle', () {
    expect(
        detalleVentaPlusIndice(
            estadoVivo: 'Venta activada', sinVerificar: false),
        'Venta activada');
    expect(detalleVentaPlusIndice(estadoVivo: null, sinVerificar: false),
        isNull);
  });
}
