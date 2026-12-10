/// P-GES-63 (1.48, F-COM): envío veraz de plantillas —
/// titular nº 5 (quién envía), texto final único para
/// previa y envío, y bloqueos verdaderos del envío.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/plantilla_mensaje.dart';

void main() {
  group('titular nº 5: quién envía plantillas', () {
    test('dueño y entrenador envían; solo lectura solo mira', () {
      // Dueño/entrenador: con sesión y sin rol de solo lectura.
      expect(
          puedeEnviarPlantillas(haySesion: true, esSoloLectura: false),
          isTrue);
      expect(
          puedeEnviarPlantillas(haySesion: true, esSoloLectura: true),
          isFalse);
      expect(
          puedeEnviarPlantillas(haySesion: false, esSoloLectura: false),
          isFalse);
    });
  });

  group('textoFinalEnvioPlantilla: previa = envío', () {
    const cierre = '\n\n— cierre de la casa 58191577';
    test('añade el cierre si el texto no lo lleva', () {
      expect(textoFinalEnvioPlantilla('Hola', cierre), 'Hola$cierre');
    });
    test('no duplica el cierre si ya lo lleva', () {
      const t = 'Hola, responde al 58191577';
      expect(textoFinalEnvioPlantilla(t, cierre), t);
    });
  });

  group('bloqueosEnvioPlantilla', () {
    test('sin bloqueos en una plantilla limpia', () {
      final r = renderPlantilla('Hola {{nombre}}', {'nombre': 'Ana'});
      expect(bloqueosEnvioPlantilla(render: r, cuerpo: 'Hola {{nombre}}'),
          isEmpty);
    });

    test('{{folio_recibo}} bloquea el envío por esta vía', () {
      const cuerpo = 'Tu folio es {{folio_recibo}}';
      final r = renderPlantilla(cuerpo, {'folio_recibo': '—'});
      final b = bloqueosEnvioPlantilla(render: r, cuerpo: cuerpo);
      expect(b, hasLength(1));
      expect(b.single, contains('folio_recibo'));
    });

    test('la sintaxis simple {folio_recibo} también bloquea', () {
      const cuerpo = 'Tu folio es {folio_recibo}';
      final r = renderPlantilla(cuerpo, const {});
      expect(bloqueosEnvioPlantilla(render: r, cuerpo: cuerpo),
          isNotEmpty);
    });

    test('una variable no permitida bloquea (saldría literal)', () {
      const cuerpo = 'Hola {{nombre}}, tu saldo es {{saldo_interno}}';
      final r = renderPlantilla(cuerpo, {'nombre': 'Ana'});
      final b = bloqueosEnvioPlantilla(render: r, cuerpo: cuerpo);
      expect(b, hasLength(1));
      expect(b.single, contains('saldo_interno'));
    });
  });
}
