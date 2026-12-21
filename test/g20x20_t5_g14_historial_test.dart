// 20×20 TRAMO 5 · Grupo 14 (historial-de-ventas): la
// búsqueda de la ficha juzga los dígitos por término y
// el período es fuente (S03-107).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/ficha_secciones.dart';

Map<String, dynamic> _pago() => {
      'titulo': 'Mensualidad',
      'subtitulo': 'Efectivo',
      'trailing': '4.000 CUP',
      'pago': {
        'metodo': 'efectivo',
        'periodo': '2024-11',
        'monto': 4000,
      },
    };

void main() {
  group('T5·G14 búsqueda por dígitos (S03-107)', () {
    test('un año encuentra el pago por su período', () {
      expect(entradaCoincideBusquedaHistorial(_pago(), '2024'),
          isTrue);
    });
    test('monto y año a la vez encuentran el pago', () {
      expect(
          entradaCoincideBusquedaHistorial(_pago(), '4000 2024'),
          isTrue);
      expect(
          entradaCoincideBusquedaHistorial(_pago(), '2500 2024'),
          isFalse);
    });
    test('el token es completo: 400 no caza 4000', () {
      expect(entradaCoincideBusquedaHistorial(_pago(), '400'),
          isFalse);
      expect(entradaCoincideBusquedaHistorial(_pago(), '4000'),
          isTrue);
    });
    test('el texto sigue mandando en su terreno', () {
      expect(
          entradaCoincideBusquedaHistorial(_pago(), 'mensualidad'),
          isTrue);
      expect(entradaCoincideBusquedaHistorial(_pago(), 'quincena'),
          isFalse);
    });
  });
}
