// 1.50 A7c-03: EstadoCargando completo solo en la primera carga.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/mi_dia.dart';

void main() {
  test('primera carga: pantalla completa; recargas: contenido vivo', () {
    expect(
        estadoCargandoPantallaCompletaMiDia(
            cargando: true, primeraCargaHecha: false),
        isTrue);
    expect(
        estadoCargandoPantallaCompletaMiDia(
            cargando: true, primeraCargaHecha: true),
        isFalse);
    expect(
        estadoCargandoPantallaCompletaMiDia(
            cargando: false, primeraCargaHecha: false),
        isFalse);
  });
}
