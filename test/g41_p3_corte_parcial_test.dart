/// 1.41 (pieza 3): un corte de sincronización parcial y
/// autorrecuperable NO se presenta como fallo.
///
/// - esCorteParcialSync reconoce SOLO los desenlaces de
///   corte a mitad (bajada_incompleta, presupuesto_agotado):
///   lo bajado quedó aplicado y el resto sigue en el próximo
///   ciclo. Un fallo de verdad (sin_conexion, sesion…) no es
///   parcial.
/// - La forma corta de la píldora dice «parcial», no «falló»,
///   para esos códigos; para los demás conserva su texto.
/// - El compositor de la frase larga ya no deja el «·»
///   suelto tras el punto final al colgar la hora.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';

void main() {
  group('esCorteParcialSync', () {
    test('los dos desenlaces de corte a mitad son parciales', () {
      expect(esCorteParcialSync('bajada_incompleta'), isTrue);
      expect(esCorteParcialSync('presupuesto_agotado'), isTrue);
    });

    test('un fallo de verdad no es parcial', () {
      expect(esCorteParcialSync('sin_conexion'), isFalse);
      expect(esCorteParcialSync('tiempo_agotado'), isFalse);
      expect(esCorteParcialSync('subida_incompleta'), isFalse);
      expect(esCorteParcialSync('sesion_invalida'), isFalse);
      expect(esCorteParcialSync('desconocido'), isFalse);
      expect(esCorteParcialSync(null), isFalse);
      expect(esCorteParcialSync(''), isFalse);
    });
  });

  group('textoCortoErrorCorrida', () {
    test('bajada incompleta dice «Bajada parcial», no «falló»',
        () {
      expect(
          textoCortoErrorCorrida(
              codigo: 'bajada_incompleta', pierna: 'bajada'),
          'Bajada parcial');
    });

    test('presupuesto agotado cortado en la bajada dice '
        '«Bajada parcial»; sin pierna, «Sincronización '
        'parcial»', () {
      expect(
          textoCortoErrorCorrida(
              codigo: 'presupuesto_agotado', pierna: 'bajada'),
          'Bajada parcial');
      expect(textoCortoErrorCorrida(codigo: 'presupuesto_agotado'),
          'Sincronización parcial');
    });

    test('los fallos de verdad conservan su forma corta', () {
      expect(
          textoCortoErrorCorrida(
              codigo: 'sin_conexion', pierna: 'bajada'),
          'La bajada falló');
      expect(
          textoCortoErrorCorrida(
              codigo: 'sin_conexion', pierna: 'subida'),
          'La subida falló');
      expect(textoCortoErrorCorrida(codigo: 'sesion_invalida'),
          'Sesión no válida');
    });
  });

  group('el «·» de la hora ya no queda suelto', () {
    test('frase completa con hora: sin punto antes del «·»',
        () {
      final txt = textoErrorCorridaPersistido(
        codigo: 'bajada_incompleta',
        pierna: 'bajada',
        horaIso: '2026-11-30T11:08:00.000',
      );
      expect(txt, contains('próximo ciclo · 11:08'));
      expect(txt, isNot(contains('. ·')));
    });

    test('frase compuesta con hora: sin punto antes del «·»',
        () {
      final txt = textoErrorCorridaPersistido(
        codigo: 'sin_conexion',
        pierna: 'bajada',
        tablas: const ['Clientes'],
        horaIso: '2026-11-30T17:05:00.000',
        hayInternet: false,
      );
      expect(txt, contains('internet · 17:05'));
      expect(txt, isNot(contains('. ·')));
    });

    test('sin hora, la frase conserva su punto final', () {
      final txt = textoErrorCorridaPersistido(
        codigo: 'bajada_incompleta',
        pierna: 'bajada',
      );
      expect(txt, endsWith('próximo ciclo.'));
    });
  });
}
