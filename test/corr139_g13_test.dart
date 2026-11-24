// Correcciones G13 (1.39): contratos de la oleada Guía/Premios.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_premios.dart';

void main() {
  group('G13-01 señales de Premios separadas', () {
    test('avisar al contador NO dispara la recarga de la Bandeja', () {
      var recargasBandeja = 0;
      void escucha() => recargasBandeja++;
      premiosAvisosExternos.addListener(escucha);
      addTearDown(() => premiosAvisosExternos.removeListener(escucha));
      // La Bandeja resuelve un vale: avisa solo al contador.
      premiosConteoAvisos.value++;
      expect(recargasBandeja, 0,
          reason:
              'si la Bandeja se escucha a sí misma, su recarga se invalida y se congela');
      // Un aviso externo real (conceder en Clientes) sí recarga.
      premiosAvisosExternos.value++;
      expect(recargasBandeja, 1);
    });

    test('las dos señales son objetos distintos', () {
      expect(identical(premiosAvisosExternos, premiosConteoAvisos),
          isFalse);
    });
  });
}
