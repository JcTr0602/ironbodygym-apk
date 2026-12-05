// Gestión 1.46 · Sistema de planes e «Realizar con IA»
// (adjudicación del pase de Neon, ADJUDICACION_SISTEMA):
// la parte de SERVICIO y funciones puras de las piezas
// G146-01 (macros del borrador), G146-05 (lectura
// estricta), G146-07 (reenvío del aviso) y G146-09
// (candado de visibilidad + errores con nombre).
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/planes_solicitudes.dart';

void main() {
  group('G146-01 · los macros del borrador viajan como dato', () {
    test('plan_ia_obtener con macros: se parsean y '
        'traeMacros es true', () {
      final b = parseBorradorPlanIa({
        'ok': true,
        'existe': true,
        'estado': 'listo',
        'contenido': 'PLAN',
        'aviso_wa': false,
        'kcal': 1520,
        'proteina_g': 115,
        'carbos_g': 150,
        'grasas_g': 50,
      });
      expect(b, isNotNull);
      expect(b!.traeMacros, isTrue);
      expect(b.kcal, 1520);
      expect(b.proteinaG, 115);
      expect(b.carbosG, 150);
      expect(b.grasasG, 50);
      expect(b.listoParaRevisar, isTrue);
    });

    test('las claves presentes a null también cuentan '
        'como «trae macros» (la IA no fijó cifras)', () {
      final b = parseBorradorPlanIa({
        'ok': true,
        'existe': true,
        'estado': 'listo',
        'contenido': 'PLAN',
        'kcal': null,
        'proteina_g': null,
        'carbos_g': null,
        'grasas_g': null,
      });
      expect(b!.traeMacros, isTrue);
      expect(b.kcal, isNull);
    });

    test('sin claves de macros (servidor anterior a '
        'G146-01): traeMacros es false y el editor '
        'conserva los del plan', () {
      final b = parseBorradorPlanIa({
        'ok': true,
        'existe': true,
        'estado': 'listo',
        'contenido': 'PLAN',
        'aviso_wa': true,
      });
      expect(b!.traeMacros, isFalse);
      expect(b.kcal, isNull);
    });
  });

  group('G146-05 · lectura estricta del borrador', () {
    test('la estricta PROPAGA el fallo de la RPC; la '
        'de siempre lo sigue tragando a null', () async {
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async =>
              throw Exception('sin red'));
      await expectLater(
          svc.planIaObtenerEstricto(63), throwsException);
      expect(await svc.planIaObtener(63), isNull);
    });

    test('la estricta devuelve el borrador parseado',
        () async {
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async => {
                'ok': true,
                'existe': true,
                'estado': 'listo',
                'contenido': 'PLAN',
                'kcal': 2000,
              });
      final b = await svc.planIaObtenerEstricto(63);
      expect(b!.listoParaRevisar, isTrue);
      expect(b.kcal, 2000);
    });
  });

  group('G146-07 · reenvío del aviso fallido', () {
    test('llama a plan_ia_aviso_reenviar con la '
        'solicitud', () async {
      final llamadas = <(String, Map<String, dynamic>?)>[];
      final svc = PlanesSolicitudesService(rpc: (nombre, params) async {
        llamadas.add((nombre, params));
        return {'ok': true, 'aviso_estado': 'pendiente'};
      });
      await svc.planIaAvisoReenviar(63);
      // (Los mapas no tienen igualdad por valor dentro
      // de un record: se compara por campos.)
      expect(llamadas, hasLength(1));
      expect(llamadas.single.$1, 'plan_ia_aviso_reenviar');
      expect(llamadas.single.$2, {'p_solicitud_id': 63});
    });

    test('el error de la RPC se propaga (la pantalla '
        'lo nombra)', () async {
      final svc = PlanesSolicitudesService(
          rpc: (nombre, params) async => throw Exception(
              'No hay un aviso fallido que reenviar'));
      await expectLater(
          svc.planIaAvisoReenviar(63), throwsException);
    });
  });

  group('G146-09 · candado de visibilidad de los '
      'botones de IA', () {
    test('el dueño siempre; el entrenador solo con '
        'foto cargada y permiso', () {
      expect(
          botonesIaVisibles(
              esDueno: true,
              permisosCargados: false,
              canEditNutrition: false),
          isTrue);
      expect(
          botonesIaVisibles(
              esDueno: false,
              permisosCargados: true,
              canEditNutrition: true),
          isTrue);
      expect(
          botonesIaVisibles(
              esDueno: false,
              permisosCargados: true,
              canEditNutrition: false),
          isFalse,
          reason: 'con foto y sin permiso, el botón no '
              'se ofrece: el servidor lo rebotaría');
      expect(
          botonesIaVisibles(
              esDueno: false,
              permisosCargados: false,
              canEditNutrition: true),
          isFalse,
          reason: 'sin foto de permisos no se afirma el '
              'permiso (fail-closed de visibilidad)');
    });
  });

  group('G146-09 · errores con nombre', () {
    test('permiso y validación no se disfrazan de '
        'conexión', () {
      expect(
          mensajeErrorPlanesIa(Exception(
              'Sin permiso para editar planes nutricionales')),
          contains('permiso'));
      expect(
          mensajeErrorPlanesIa(Exception(
              'El contenido del plan supera 30000 caracteres')),
          contains('30.000'));
      expect(
          mensajeErrorPlanesIa(
              Exception('Este invitado ya es cliente')),
          contains('ya es cliente'));
      expect(
          mensajeErrorPlanesIa(
              Exception('La solicitud ya fue atendida')),
          contains('atendida'));
    });

    test('lo no reconocido cae en el texto de conexión',
        () {
      expect(mensajeErrorPlanesIa(Exception('SocketException: caído')),
          contains('conexión'));
    });
  });
}
