// 20×20 · Tramo 5 · Grupo 7 (precios-vigentes): pines de
// contrato sobre la fuente — la decisión «ningún precio se
// pinta si no es el vigente cargado; toda tarifa especial se
// confirma con identidad, alcance e importes por método»
// vive en pantallas (inscribir, cobro, preview, tarifas) sin
// superficie pura nueva: se fija por contrato de fuente,
// como los pines del grupo 4.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String src(String ruta) => File(ruta).readAsStringSync();

void main() {
  final inscribir = src('lib/ui/inscribir.dart');
  final ventaInsc = src('lib/ui/venta_suplemento_inscripcion.dart');
  final dialogo = src('lib/ui/dialogo_pago.dart');
  final preview = src('lib/ui/preview_cobro.dart');
  final tarifas = src('lib/ui/tarifas_especiales.dart');

  test('S04-01: fuera el mapa de precios de referencia', () {
    expect(inscribir.contains('kPreciosReferenciaInscripcion'), isFalse);
    expect(inscribir.contains("'mensual': 2000.0"), isFalse);
    expect(inscribir.contains('Cargando precios vigentes…'), isTrue);
    expect(inscribir.contains('etiquetaPrecio'), isTrue);
  });

  test('S04-05: _montoPeriodo sin null-asserts, con PrecioNoDisponible',
      () {
    expect(inscribir.contains("precios['semanal']!"), isFalse);
    expect(inscribir.contains("precios['transfer']!"), isFalse);
    expect(inscribir.contains('_precioMapa(precios'), isTrue);
    expect(inscribir.contains('throw PrecioNoDisponible(clave)'), isTrue);
  });

  test('S04-03: el resumen no pinta la tarifa de menor sin cargar', () {
    expect(inscribir.contains('Cargando tarifa de menor…'), isTrue);
    expect(
        inscribir.contains('Tarifa de menor no disponible: no se'), isTrue);
  });

  test('S04-32: el método se elige antes que el período', () {
    final iMetodo = inscribir.indexOf("const Text('Método de pago:'");
    final iPeriodo = inscribir.indexOf("const Text('Período inicial:'");
    expect(iMetodo, greaterThan(0));
    expect(iPeriodo, greaterThan(iMetodo));
  });

  test('S04-124: el fallo de ajustes no asienta la carga y reintenta',
      () {
    expect(ventaInsc.contains('_ajustesFallo = true'), isTrue);
    expect(ventaInsc.contains('Sin mensualidad vigente: reintentar'),
        isTrue);
    // La decisión S04-120 (asentar con error) quedó derogada.
    expect(
        ventaInsc
            .contains('con error la lectura también se asienta'),
        isFalse);
  });

  test('S05-42: sin precio se degrada la oferta, no se aborta todo',
      () {
    expect(dialogo.contains('tipos_sin_precio_retirados'), isTrue);
    expect(dialogo.contains('Sin precio vigente: no se ofrece'), isTrue);
  });

  test('S05-55/56: etiqueta a la fecha del pago y aviso calculado',
      () {
    expect(dialogo.contains('isoFechaHabana(fechaPago)'), isTrue);
    expect(dialogo.contains('montoEtiqueta(tm)'), isTrue);
    expect(
        dialogo.contains("orElse: () => tipos.first"), isFalse);
  });

  test('S05-87/88: avisos previos conservados y fallo registrado',
      () {
    expect(preview.contains('avisosPrevios'), isTrue);
    expect(preview.contains('recotizacion_fallo'), isTrue);
  });

  test('S05-119..135: tarifas con estándar, conteo y periodo primero',
      () {
    expect(tarifas.contains('isThreeLine: true'), isFalse);
    expect(tarifas.contains('_montoTextoConfig'), isTrue);
    expect(tarifas.contains('clientes afectados'), isTrue);
    expect(tarifas.contains('nombres_multi_fallo'), isTrue);
    expect(tarifas.contains('Cliente sin nombre (id'), isTrue);
    expect(tarifas.contains('afectadosOrd'), isTrue);
    // El Periodo va antes que el campo de efectivo en el form.
    final iPeriodo = tarifas.indexOf("etiqueta: 'Periodo'");
    final iEfectivo = tarifas.indexOf("controller: _efectivoCtrl");
    expect(iPeriodo, greaterThan(0));
    expect(iEfectivo, greaterThan(iPeriodo));
  });
}
