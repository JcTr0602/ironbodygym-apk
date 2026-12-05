// Gestión 1.45 · IA-PLAN-145 («Realizar con IA», parte
// de app): el parseo del borrador y de las columnas ia_*
// del listado, la guarda dura del modo borrador y el
// cableado del servicio contra las RPC de la fundación
// (plan_ia_pedir / plan_ia_obtener / plan_ia_resolver)
// con el puerto inyectado.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/planes_solicitudes.dart';

void main() {
  group('parseBorradorPlanIa', () {
    test('borrador listo con contenido: listoParaRevisar', () {
      final b = parseBorradorPlanIa({
        'ok': true,
        'existe': true,
        'estado': 'listo',
        'contenido': 'DESAYUNO\n...',
        'aviso_wa': true,
        'error': null,
      });
      expect(b, isNotNull);
      expect(b!.listoParaRevisar, isTrue);
      expect(b.avisoWa, isTrue);
    });

    test('la guarda dura: listo SIN contenido no abre '
        'el modo borrador; tampoco pedido/armando/fallo', () {
      for (final (estado, contenido) in [
        ('listo', null),
        ('listo', '   '),
        ('pedido', 'DESAYUNO'),
        ('armando', 'DESAYUNO'),
        ('fallo', 'DESAYUNO'),
      ]) {
        final b = parseBorradorPlanIa({
          'ok': true,
          'existe': true,
          'estado': estado,
          'contenido': contenido,
        });
        expect(b!.listoParaRevisar, isFalse,
            reason: 'estado=$estado contenido=$contenido');
      }
    });

    test('sin borrador y formas rotas', () {
      expect(parseBorradorPlanIa({'ok': true, 'existe': false})!
          .existe, isFalse);
      expect(parseBorradorPlanIa(null), isNull);
      expect(parseBorradorPlanIa('texto'), isNull);
      expect(parseBorradorPlanIa({'ok': false}), isNull);
    });
  });

  group('el listado extendido', () {
    test('las columnas ia_* se parsean; sin ellas, la '
        'fila se lee como siempre (null)', () {
      final con = parseSolicitudesPlanPendientes([
        {
          'id': 63,
          'cliente_id': 207,
          'nombre': 'Angélica Ruiz Hernández',
          'tipo': 'nuevo',
          'objetivo': 'Definición y tonificación',
          'ia_estado': 'fallo',
          'ia_error': 'Faltan datos: peso/altura',
          'aviso_estado': null,
        },
      ]).single;
      expect(con.iaEstado, 'fallo');
      expect(con.iaError, 'Faltan datos: peso/altura');

      final sin = parseSolicitudesPlanPendientes([
        {'id': 64, 'cliente_id': 100, 'nombre': 'Otro'},
      ]).single;
      expect(sin.iaEstado, isNull);
      expect(sin.iaError, isNull);
    });
  });

  group('el servicio habla con las RPC de la fundación', () {
    test('pedir / obtener / resolver con sus parámetros',
        () async {
      final llamadas = <(String, Map<String, dynamic>?)>[];
      final svc = PlanesSolicitudesService(rpc: (nombre, params) async {
        llamadas.add((nombre, params));
        if (nombre == 'plan_ia_obtener') {
          return {
            'ok': true,
            'existe': true,
            'estado': 'listo',
            'contenido': 'PLAN',
            'aviso_wa': false,
          };
        }
        return {'ok': true};
      });
      await svc.planIaPedir(63, avisoWa: true);
      final b = await svc.planIaObtener(63);
      await svc.planIaResolver(63, 'aprobado', avisoWa: false);
      expect(llamadas.map((l) => l.$1),
          ['plan_ia_pedir', 'plan_ia_obtener', 'plan_ia_resolver']);
      expect(llamadas[0].$2,
          {'p_solicitud_id': 63, 'p_aviso_wa': true});
      expect(llamadas[2].$2, {
        'p_solicitud_id': 63,
        'p_resultado': 'aprobado',
        'p_aviso_wa': false,
      });
      expect(b!.listoParaRevisar, isTrue);
    });

    test('obtener con la RPC caída devuelve null (el '
        'editor sigue como siempre), nunca lanza', () async {
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async =>
              throw Exception('sin red'));
      expect(await svc.planIaObtener(63), isNull);
    });
  });
}
