/// P-GES-09/10 (1.48): registro canónico único de errores de
/// sync, clasificador con contexto estructurado, desconocido
/// ≠ transitorio y normalización de motivos en explicacionOp.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/errores_sync.dart';

void main() {
  group('P-GES-09 · registro canónico', () {
    test('todo código del clasificador está en el registro', () {
      for (final c in [
        'permiso_camara',
        'disco_lleno',
        'sesion_caducada',
        'sin_conexion',
        'servidor_caido',
        'validacion_negocio',
        'conflicto_edicion',
        'no_encontrado',
        'desconocido',
        'presupuesto_agotado',
        'bajada_incompleta',
      ]) {
        expect(registroErroresSync.containsKey(c), isTrue, reason: c);
        expect(esCodigoErrorSync(c), isTrue, reason: c);
      }
    });

    test('la frase completa deriva del registro', () {
      final txt = textoErrorCorridaPersistido(codigo: 'presupuesto_agotado');
      expect(txt, contains('presupuesto de tiempo y red'));
      expect(codigoErrorSyncConFraseCompleta('presupuesto_agotado'), isTrue);
      expect(codigoErrorSyncConFraseCompleta('sin_conexion'), isFalse);
    });

    test(
        'el HTTP manda sobre el texto: 401 con «status» no es '
        'multimedia', () {
      final ec = traducirErrorSync(Exception('upload status check failed'),
          httpStatus: 401);
      expect(ec.codigo, 'sesion_caducada');
      expect(ec.tipo, TipoErrorSync.auth);
    });

    test(
        'sin código HTTP, «status» tampoco clasifica foto: el '
        'contains(tus) a pelo murió', () {
      final ec = traducirErrorSync(Exception('status desconocido raro'));
      expect(ec.codigo, isNot('foto_subida_fallida'));
    });

    test('un fallo de autenticación con «upload» es de sesión', () {
      final ec = traducirErrorSync(Exception('upload unauthorized by server'));
      expect(ec.codigo, 'sesion_caducada');
    });

    test('TUS como token sí clasifica multimedia', () {
      final ec = traducirErrorSync(Exception('tus: creation failed'));
      expect(ec.codigo, 'foto_subida_fallida');
    });

    test('desconocido ≠ transitorio: sin botón de reintentar', () {
      final ec = traducirErrorSync(Exception('xyzzy sin clasificar'));
      expect(ec.codigo, 'desconocido');
      expect(ec.tipo, TipoErrorSync.desconocido);
      expect(ec.tipo, isNot(TipoErrorSync.transitorio));
      expect(ec.accionBoton, AccionBoton.entendido);
    });

    test('controles: 409 conflicto y 404 permanente por código', () {
      expect(
          traducirErrorSync('x', httpStatus: 409).codigo, 'conflicto_edicion');
      expect(traducirErrorSync('x', httpStatus: 404).tipo,
          TipoErrorSync.permanente);
    });
  });

  group('P-GES-10 · explicacionOp normalizada y por rol', () {
    test('CAMPO-15 dispara con mayúsculas y acentos variados', () {
      final e = explicacionOp(
        estado: 'rechazada',
        error: 'LIQUIDACIÓN del PROPIO DUEÑO no aceptada',
      );
      expect(e.motivo, contains('No es un fallo'));
    });

    test('cobro repetido dispara sin el literal exacto', () {
      final e = explicacionOp(
        estado: 'necesita_revision',
        error: 'COBRO REPETIDO EL MISMO DÍA según el servidor',
      );
      expect(e.motivo, contains('Cobro repetido el mismo día'));
    });

    test('la acción de revisión habla al dueño en su rol', () {
      final delDueno = explicacionOp(
        estado: 'necesita_revision',
        error: 'motivo cualquiera del servidor',
        esDueno: true,
      );
      expect(delDueno.accion, contains('La decides tú'));
      final delEntrenador = explicacionOp(
        estado: 'necesita_revision',
        error: 'motivo cualquiera del servidor',
        esDueno: false,
      );
      expect(delEntrenador.accion, contains('La decide el dueño'));
    });

    test('normalizarMotivoSync baja y desacentúa', () {
      expect(normalizarMotivoSync('  LIQUIDACIÓN Dueño '), 'liquidacion dueno');
    });

    test('el descarte definitivo se reconoce normalizado', () {
      expect(esDescarteDefinitivoDueno('Operación DESCARTADA POR EL DUEÑO'),
          isTrue);
    });
  });
}
