/// Carril corr139-tienda · Nº16 (G2-02): tipos personalizados
/// al inscribir — la regla de guardado (la visibilidad por rol
/// vive en _cargarTiposCustom de inscribir.dart, que no carga
/// tipos si la sesión no es del dueño).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/inscribir.dart';

void main() {
  group('Nº16 G2-02 · tipoCustomListoParaGuardar', () {
    test('sin selección NO se puede guardar (era el alta de '
        '30 días a 0 CUP)', () {
      expect(
          tipoCustomListoParaGuardar(
              haySeleccion: false, dias: 30, monto: 0),
          isFalse);
    });

    test('con selección pero monto o días en cero tampoco', () {
      expect(
          tipoCustomListoParaGuardar(
              haySeleccion: true, dias: 30, monto: 0),
          isFalse);
      expect(
          tipoCustomListoParaGuardar(
              haySeleccion: true, dias: 0, monto: 1000),
          isFalse);
    });

    test('con selección, días y monto positivos sí (la '
        '«Oferta 50%» del dueño)', () {
      expect(
          tipoCustomListoParaGuardar(
              haySeleccion: true, dias: 30, monto: 1000),
          isTrue);
    });
  });
}
