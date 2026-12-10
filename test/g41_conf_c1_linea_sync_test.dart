/// G41 (AUD-CONFIRMACIONES C1): la línea de última
/// sincronización no cuenta las 'enviada' como «por
/// subir». En la captura del 2026-11-30 la misma pantalla
/// decía «Confirmación pendiente» (héroe) y «2 por subir»
/// (línea) de dos ops que YA habían subido: la demora de
/// la confirmación se inflaba con tiempo que se quemó
/// antes de subir.
///
/// Contrato de textoLineaUltimaSync: «por subir» =
/// pendiente + error; las enviadas se dicen aparte
/// («N esperando confirmación»); con solo enviadas la
/// línea NO dice «todo subido».
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/cola.dart';

void main() {
  group('C1 · textoLineaUltimaSync', () {
    test('sin sincronización previa, como siempre', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '09:00', pendientes: 0, fallidos: 0),
          'Aún no se ha sincronizado en este teléfono');
    });

    test('los fallidos mandan sobre el resto', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '30/11 16:34',
              pendientes: 2,
              fallidos: 1,
              esperandoConfirmacion: 2),
          'Última sincronización: 30/11 16:34 · 1 requiere revisión');
    });

    test('solo por subir: el texto de siempre', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '30/11 16:34', pendientes: 3, fallidos: 0),
          'Última sincronización: 30/11 16:34 · 3 por subir');
    });

    test('el caso espina: 2 enviadas ya no son «2 por subir»', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '30/11 16:34',
              pendientes: 0,
              fallidos: 0,
              esperandoConfirmacion: 2),
          'Última sincronización: 30/11 16:34 · '
          '2 esperando confirmación');
    });

    test('por subir y esperando se dicen los dos, separados', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '30/11 16:34',
              pendientes: 2,
              fallidos: 0,
              esperandoConfirmacion: 1),
          'Última sincronización: 30/11 16:34 · 2 por subir · '
          '1 esperando confirmación');
    });

    test('sin nada pendiente ni esperando: todo subido', () {
      expect(
          textoLineaUltimaSync(
              horaCorta: '30/11 16:34',
              pendientes: 0,
              fallidos: 0,
              esperandoConfirmacion: 0),
          'Última sincronización: 30/11 16:34 · todo subido');
    });
  });
}
