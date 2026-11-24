// corr139-g11 — Correcciones adjudicadas G11 (+G15-05):
// identidad/autoría fail-closed (G11-01/G11-02/G15-05),
// fiados en Auditoría por Persona (G11-09), estados válidos
// de incidencias sync (G11-04), fecha acotada (G11-06),
// riesgo sin anulados (G11-11), badge con visibilidad
// (G11-14) y turnos cortos de espejos (G11-03).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/auditoria_persona.dart';
import 'package:ironbody_gym/negocio.dart' show esEstadoResolucionSyncValido;
import 'package:ironbody_gym/ui/actividad.dart';
import 'package:ironbody_gym/ui/auditoria.dart';
import 'package:ironbody_gym/ui/auditoria_silenciosa.dart'
    show turnosCortosDeEspejos;
import 'package:ironbody_gym/ui/incidencias/editar_incidencia.dart'
    show fechaInicialSelectorIncidencia;
import 'package:ironbody_gym/ui/riesgo.dart'
    show pagoCuentaParaRiesgo, pagosValidosParaRiesgo;

Map<String, dynamic> opCon(
        {String? firmaTexto, int? firmaNum, int? columna, String tipo = 'pago_mensual'}) =>
    {
      'tipo': tipo,
      'payload': jsonEncode({
        if (firmaTexto != null) 'registrado_por_nombre': firmaTexto,
        if (firmaNum != null) 'registrado_por': firmaNum,
      }),
      if (columna != null) 'telegram_id': columna,
    };

void main() {
  group('G11-02 esOpMiaAuditoria (fail-closed, columna manda)', () {
    test('sin firma alguna: NO es mía en Auditoría', () {
      expect(
          esOpMiaAuditoria(opCon(), miActor: 'Duany', miTelegramId: 111),
          isFalse);
    });

    test('sin firma: la esOpMia por defecto conserva su regla legacy', () {
      expect(esOpMia(opCon(), miActor: 'Duany', miTelegramId: 111), isTrue);
    });

    test('columna telegram_id de otro manda sobre mi nombre en el payload',
        () {
      final op = opCon(firmaTexto: 'Duany', columna: 222);
      expect(
          esOpMiaAuditoria(op, miActor: 'Duany', miTelegramId: 111),
          isFalse);
      expect(esOpMia(op, miActor: 'Duany', miTelegramId: 111), isFalse);
    });

    test('columna telegram_id propia acredita aunque el payload no firme',
        () {
      final op = opCon(columna: 111, tipo: 'anular_pago');
      expect(
          esOpMiaAuditoria(op, miActor: 'Duany', miTelegramId: 111),
          isTrue);
    });

    test('columna como texto numérico también se lee', () {
      final op = {'tipo': 'liquidar_caja', 'payload': '{}', 'telegram_id': '111'};
      expect(
          esOpMiaAuditoria(op, miActor: 'Duany', miTelegramId: 111),
          isTrue);
      expect(actorIdColumnaDeOp(op), 111);
    });

    test('firma numérica del payload sigue mandando sobre el texto', () {
      final op = opCon(firmaTexto: 'Duany', firmaNum: 222);
      expect(
          esOpMiaAuditoria(op, miActor: 'Duany', miTelegramId: 111),
          isFalse);
    });

    test('opVisibleEnAuditoria soloMias no acredita sin firma', () {
      expect(
          opVisibleEnAuditoria(opCon(), FiltroAuditoria.soloMias,
              miActor: 'Duany', miTelegramId: 111),
          isFalse);
    });
  });

  group('G11-01 esActividadPropia con identidad de la op', () {
    test('op en cola firmada por otro telegram_id no es propia', () {
      expect(
          esActividadPropia(
              {'_en_cola': true, 'actor': 'Gabriel', '_actor_tid': 222},
              miActor: 'Duany',
              miTelegramId: 111),
          isFalse);
    });

    test('op en cola con mi columna sí es propia', () {
      expect(
          esActividadPropia(
              {'_en_cola': true, 'actor': 'Duany', '_actor_tid': 111},
              miActor: 'Duany',
              miTelegramId: 111),
          isTrue);
    });

    test('op en cola con claves de identidad pero SIN firma no es propia',
        () {
      expect(
          esActividadPropia(
              {'_en_cola': true, 'actor': '', '_actor_tid': null, '_actor_firma': null},
              miActor: 'Duany',
              miTelegramId: 111),
          isFalse);
    });

    test('ítem legado sin claves de identidad conserva la regla anterior',
        () {
      expect(esActividadPropia({'_en_cola': true, 'actor': ''}), isTrue);
    });
  });

  group('G11-14 actividadCuentaParaBadge', () {
    final clienteMio = <int, Map<String, dynamic>>{
      5: {'id': 5, 'registrado_por': 111, 'registrado_por_nombre': 'Duany'},
    };
    test('dueño cuenta todo', () {
      expect(
          actividadCuentaParaBadge(
              {'actor': 'Gabriel', 'accion': 'pago_diario'},
              esDueno: true,
              verTodosPagos: false,
              porId: const {},
              protegidosIds: const {},
              nombresProtegidos: const {}),
          isTrue);
    });

    test('no-dueño no cuenta actividad de un protegido', () {
      expect(
          actividadCuentaParaBadge(
              {'actor': 'Duany', 'accion': 'pago_mensual', 'cliente_id': 9},
              esDueno: false,
              verTodosPagos: false,
              porId: clienteMio,
              protegidosIds: {9},
              nombresProtegidos: const {},
              miActor: 'Duany',
              miTelegramId: 111),
          isFalse);
    });

    test('no-dueño sí cuenta el pago mensual de SU cliente cobrado por otro',
        () {
      expect(
          actividadCuentaParaBadge(
              {'actor': 'Jc', 'accion': 'pago_mensual', 'cliente_id': 5},
              esDueno: false,
              verTodosPagos: false,
              porId: clienteMio,
              protegidosIds: const {},
              nombresProtegidos: const {},
              miActor: 'Duany',
              miTelegramId: 111),
          isTrue);
    });

    test('no-dueño no cuenta el pago diario de otro entrenador', () {
      expect(
          actividadCuentaParaBadge(
              {'actor': 'Gabriel', 'accion': 'pago_diario', 'cliente_id': 5},
              esDueno: false,
              verTodosPagos: false,
              porId: clienteMio,
              protegidosIds: const {},
              nombresProtegidos: const {},
              miActor: 'Duany',
              miTelegramId: 111),
          isFalse);
    });
  });

  group('G11-09 auditarDineroPersona: fiados y reverso de dosis', () {
    const persona =
        PersonaApk(id: 'uuid-duany', telegramId: 111, nombre: 'Duany');
    Map<String, dynamic> venta(Map<String, dynamic> extra) => {
          'fecha': '2026-11-10',
          'registrado_por': 111,
          'moneda': 'CUP',
          'total': 1000.0,
          ...extra,
        };

    test('fiado sin saldar no suma ni cuenta; saldado sí', () {
      final d = auditarDineroPersona(
        persona: persona,
        desdeIso: '2026-11-01',
        hastaIso: '2026-11-30',
        pagos: const [],
        pagosDiarios: const [],
        ventasSuplementos: [
          venta({'es_fiado': 1, 'fiado_saldado': 0}),
          venta({'es_fiado': 1, 'fiado_saldado': 1}),
          venta({}),
        ],
        ventasServicios: const [],
        cierres: const [],
      );
      expect(d.ventasSuplementos, 2);
      expect(d.suplementosTotal, 2000);
    });

    test('la serie diaria tampoco pinta el fiado sin saldar', () {
      final serie = serieCobrosPorDia(
        persona: persona,
        desdeIso: '2026-11-10',
        hastaIso: '2026-11-10',
        pagos: const [],
        pagosDiarios: const [],
        ventasSuplementos: [venta({'es_fiado': true, 'fiado_saldado': false})],
        ventasServicios: const [],
      );
      expect(serie.single['total'], 0);
    });

    test('el reverso de dosis descuenta el conteo de ventas', () {
      final d = auditarDineroPersona(
        persona: persona,
        desdeIso: '2026-11-01',
        hastaIso: '2026-11-30',
        pagos: const [],
        pagosDiarios: const [],
        ventasSuplementos: const [],
        ventasServicios: [
          {
            'fecha': '2026-11-10',
            'registrado_por': 111,
            'cantidad': 1,
            'precio_unitario': 50.0,
            'comision_unitaria': 5.0,
          },
          {
            'fecha': '2026-11-11',
            'registrado_por': 111,
            'cantidad': -1,
            'precio_unitario': 50.0,
            'comision_unitaria': 5.0,
          },
        ],
        cierres: const [],
      );
      expect(d.ventasDosis, 0);
      expect(d.dosisTotal, 0);
    });
  });

  group('G11-04 estados válidos de resolución sync', () {
    test('solo aprobada y descartada son resueltas', () {
      expect(esEstadoResolucionSyncValido('aprobada'), isTrue);
      expect(esEstadoResolucionSyncValido('descartada'), isTrue);
      expect(esEstadoResolucionSyncValido('pendiente'), isFalse);
      expect(esEstadoResolucionSyncValido('corrupto'), isFalse);
      expect(esEstadoResolucionSyncValido(''), isFalse);
      expect(esEstadoResolucionSyncValido(null), isFalse);
    });
  });

  group('G11-06 fechaInicialSelectorIncidencia acota al rango', () {
    final hoy = DateTime(2026, 11, 24);
    final ultimo = hoy.add(const Duration(days: 365));
    test('fecha límite vencida (antes de hoy) sube a hoy', () {
      expect(
          fechaInicialSelectorIncidencia(
              fechaLimite: DateTime(2026, 11, 1), hoy: hoy, ultimo: ultimo),
          hoy);
    });
    test('fecha dentro del rango se conserva', () {
      final f = DateTime(2026, 12, 5);
      expect(
          fechaInicialSelectorIncidencia(
              fechaLimite: f, hoy: hoy, ultimo: ultimo),
          f);
    });
    test('sin fecha: hoy + 3 días', () {
      expect(
          fechaInicialSelectorIncidencia(hoy: hoy, ultimo: ultimo),
          hoy.add(const Duration(days: 3)));
    });
    test('fecha más allá del último baja al último', () {
      expect(
          fechaInicialSelectorIncidencia(
              fechaLimite: ultimo.add(const Duration(days: 30)),
              hoy: hoy,
              ultimo: ultimo),
          ultimo);
    });
  });

  group('G11-11 riesgo: pagos anulados fuera', () {
    test('pagoCuentaParaRiesgo rechaza anulados por flag y por estado', () {
      expect(pagoCuentaParaRiesgo({'anulado': 1}), isFalse);
      expect(pagoCuentaParaRiesgo({'anulada': true}), isFalse);
      expect(pagoCuentaParaRiesgo({'estado': 'anulado'}), isFalse);
      expect(pagoCuentaParaRiesgo({'estado': 'aplicado'}), isTrue);
      expect(pagoCuentaParaRiesgo({}), isTrue);
    });
    test('pagosValidosParaRiesgo filtra la lista', () {
      expect(
          pagosValidosParaRiesgo([
            {'monto': 2000},
            {'monto': 2000, 'anulado': 1},
            {'monto': 500, 'estado': 'anulada'},
          ]).length,
          1);
    });
  });

  group('G11-03 turnosCortosDeEspejos', () {
    test('detecta el turno corto de OTRO teléfono vía espejos', () {
      final cortos = turnosCortosDeEspejos(
        aperturas: [
          {
            'turno_id': 't1',
            'fecha_turno': '2026-11-20',
            'turno': 'mañana',
            'telegram_id': 222,
            'entrenador_nombre': 'Gabriel',
            'hora_apertura': '2026-11-20T08:00:00-05:00',
          },
          {
            'turno_id': 't2',
            'fecha_turno': '2026-11-20',
            'turno': 'tarde',
            'telegram_id': 111,
            'entrenador_nombre': 'Duany',
            'hora_apertura': '2026-11-20T14:00:00-05:00',
          },
        ],
        cierres: [
          {
            'turno_id': 't1',
            'fecha': '2026-11-20',
            'turno': 'mañana',
            'telegram_id': 222,
            'hora_cierre': '2026-11-20T08:20:00-05:00',
          },
          {
            'turno_id': 't2',
            'fecha': '2026-11-20',
            'turno': 'tarde',
            'telegram_id': 111,
            'hora_cierre': '2026-11-20T18:00:00-05:00',
          },
        ],
        umbralMin: 30,
      );
      expect(cortos.length, 1);
      expect(cortos.single['minutos'], 20);
      expect(cortos.single['telegram_id'], 222);
    });

    test('sin hora de cierre legible no se inventa duración', () {
      final cortos = turnosCortosDeEspejos(
        aperturas: [
          {
            'turno_id': 't1',
            'fecha_turno': '2026-11-20',
            'turno': 'mañana',
            'telegram_id': 222,
            'hora_apertura': '2026-11-20T08:00:00-05:00',
          },
        ],
        cierres: [
          {'turno_id': 't1', 'fecha': '2026-11-20', 'turno': 'mañana'},
        ],
        umbralMin: 30,
      );
      expect(cortos, isEmpty);
    });
  });
}
