// F3B-29 (Gestión 1.48, E-F3B-SIS): Registro y Copia
// abren con la respuesta — la frase de la tarjeta-
// resumen de Copia es pura y no inventa fecha ni
// verificación que no consten.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/panel_resto_config.dart';

void main() {
  group('F3B-29 · resumen de Copia', () {
    test('sin copias: lo dice, sin fecha inventada', () {
      final r = resumenCopiaSeguridad(const []);
      expect(r.titulo, contains('Aún no hay copias'));
      expect(r.texto, isNot(contains('verificada el')));
    });
    test('última verificada: título y fecha', () {
      final r = resumenCopiaSeguridad([
        {'fecha': '2026-12-09T10:00:00', 'verificada': true},
        {'fecha': '2026-11-01T10:00:00', 'verificada': false},
      ]);
      expect(r.titulo, 'Copia verificada');
      expect(r.texto, contains('09/12/2026'));
    });
    test('la que manda es la ÚLTIMA (la primera del registro)', () {
      final r = resumenCopiaSeguridad([
        {'fecha': '2026-12-09T10:00:00', 'verificada': false},
        {'fecha': '2026-11-01T10:00:00', 'verificada': true},
      ]);
      expect(r.titulo, 'Última copia sin verificar');
    });
    test('con error de verificación no se dice «verificada»', () {
      final r = resumenCopiaSeguridad([
        {
          'fecha': '2026-12-09T10:00:00',
          'verificada': false,
          'verificacion_error': 'boom',
        },
      ]);
      expect(r.titulo, contains('no se pudo verificar'));
      expect(r.titulo, isNot('Copia verificada'));
    });
  });
}
