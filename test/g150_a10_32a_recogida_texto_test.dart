// 1.50 · A10-32·a: consecuenciaRecogida redondea los
// montos SOLO al pintarlos — nada de «30.0» ni de ruido
// binario («0.30000000000000004») en el texto del flujo
// de recogida; los valores calculados no cambian.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/sis_admin.dart';

void main() {
  group('A10-32·a · consecuenciaRecogida pinta montos limpios', () {
    test('la sobra entera se pinta sin decimales', () {
      expect(consecuenciaRecogida(pendiente: 100, recogido: 130),
          'Cubre el pendiente y quedan 30 anticipados');
    });

    test('el ruido binario de la resta no llega al texto', () {
      // 0.3 + 0.3 + ... en binario: pendiente 1, recogido 1.3
      // deja sobra 0.30000000000000004 en crudo.
      final t = consecuenciaRecogida(pendiente: 1, recogido: 1.3);
      expect(t, 'Cubre el pendiente y quedan 0.3 anticipados');
    });

    test('lo que falta se pinta limpio y los centavos reales quedan', () {
      expect(consecuenciaRecogida(pendiente: 100, recogido: 40),
          'Queda pendiente 60 por entregar');
      expect(consecuenciaRecogida(pendiente: 100.5, recogido: 40),
          'Queda pendiente 60.5 por entregar');
    });

    test('los casos sin monto no cambian', () {
      expect(consecuenciaRecogida(pendiente: 100, recogido: 100),
          'Cubre el pendiente');
      expect(consecuenciaRecogida(pendiente: 0, recogido: 50),
          'Queda anticipada: no había pendiente');
    });
  });
}
