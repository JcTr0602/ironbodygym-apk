// 1.25 T46 + T47: la barra de antigüedad de atrasados y
// el chip único de estado con fecha de la fila de cliente.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/buscar.dart';
import 'package:ironbody_gym/ui/componentes.dart';

void main() {
  test('T46: la barra crece con el atraso y se llena a los 60 días', () {
    expect(fraccionBarraAtraso(0), 0.0);
    expect(fraccionBarraAtraso(-3), 0.0);
    expect(fraccionBarraAtraso(30), 0.5);
    expect(fraccionBarraAtraso(60), 1.0);
    expect(fraccionBarraAtraso(120), 1.0);
  });

  // 1.36 (136-233): el texto va DATO-PRIMERO — este test
  // fijaba la composición anterior («Venció fecha · hace
  // N días»), que la fila declara errónea porque la
  // ellipsis a 1 línea se comía el «hace N días».
  test('T47: chip de vencido con fecha y días en singular/plural', () {
    final c5 = chipEstadoFila(dias: -5, pagadoHasta: '2026-10-28');
    expect(c5.estado, EstadoMembresia.vencido);
    // 1.39 (GC-03): la fecha del chip va corta (dd/mm, sin
    // año — el año vive en la ficha) y APARTE de la frase:
    // el badge la pinta como segmento fijo que nunca se
    // recorta.
    expect(c5.texto, 'Hace 5 días · venció');
    expect(c5.fecha, '28/10');
    final c1 = chipEstadoFila(dias: -1, pagadoHasta: '2026-11-04');
    expect(c1.texto, 'Hace 1 día · venció');
    expect(c1.fecha, '04/11');
  });

  test('T47: chip de hoy, por vencer y al día', () {
    final hoy = chipEstadoFila(dias: 0, pagadoHasta: '2026-11-05');
    expect(hoy.estado, EstadoMembresia.porVencer);
    expect(hoy.texto, 'Vence hoy ·');
    expect(hoy.fecha, '05/11');
    final en4 = chipEstadoFila(dias: 4, pagadoHasta: '2026-11-09');
    expect(en4.estado, EstadoMembresia.porVencer);
    expect(en4.texto, 'En 4 días · vence');
    expect(en4.fecha, '09/11');
    final en1 = chipEstadoFila(dias: 1, pagadoHasta: '2026-11-06');
    expect(en1.texto, 'En 1 día · vence');
    expect(en1.fecha, '06/11');
    final alDia = chipEstadoFila(dias: 20, pagadoHasta: '2026-11-25');
    expect(alDia.estado, EstadoMembresia.alDia);
    expect(alDia.texto, 'Al día · vence');
    expect(alDia.fecha, '25/11');
  });

  test('T47: sin fecha es SIN PAGOS gris, nunca «al día»', () {
    final c = chipEstadoFila(dias: null, pagadoHasta: null);
    expect(c.estado, EstadoMembresia.sinPagos);
    expect(c.texto, 'SIN PAGOS · sin fecha');
  });
}
