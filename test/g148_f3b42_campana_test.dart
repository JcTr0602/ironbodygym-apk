import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/campana_wa.dart';

/// F3B-42 · Campaña WhatsApp: asistente en 3 pasos
/// (Audiencia · Mensaje · Revisión).
void main() {
  group('F3B-42 · etiquetaAudienciaCampana', () {
    test('las tres audiencias se nombran como en los chips', () {
      expect(etiquetaAudienciaCampana('sin_activar'),
          'Con acceso sin activar');
      expect(etiquetaAudienciaCampana('sin_acceso'), 'Sin acceso');
      expect(etiquetaAudienciaCampana('activos'), 'Activos con app');
    });

    test('un valor desconocido cae en la audiencia por defecto', () {
      expect(etiquetaAudienciaCampana('otra'),
          'Con acceso sin activar');
    });
  });
}
