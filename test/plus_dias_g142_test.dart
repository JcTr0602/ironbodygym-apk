// G142 — días personalizados (1–365) en «Dar Plus de cortesía».
//
// La pieza original (v1.12.0 F3) abrió el campo solo para
// 'vida_extender'; G142 lo abre también para 'plus_cortesia'
// con la MISMA validación. El diálogo (_DialogoLote) es privado
// y no se puede bombear desde test, así que su decisión vive en
// las funciones puras de lib/ui/invitados.dart
// (admiteDiasPersonalizadosLote / diasEfectivosLote /
// diasPersonalizadoInvalidoLote, @visibleForTesting) y el
// diálogo delega en ellas: lo que se caza aquí ES lo que el
// botón Confirmar usa (onPressed nulo si _diasInvalido).
//
// Costura RPC: la misma de la pieza original
// (InvitadosService con rpc inyectada + AccionLoteInvitados,
// cf. test/invitados_lote_test.dart): el diálogo entrega
// params.dias y el ejecutor lo pone en p_dias tal cual.
//
// NOTA DE ALCANCE: vacío = usa el preset (campo «opcional»,
// igual que en F3). El encargo pedía bloquear «texto vacío»;
// eso contradice la «misma validación» de F3 y el hint del
// propio campo, así que vacío sigue siendo válido y el caso
// inválido de texto es el NO numérico ('abc'). Si el
// coordinador quería vacío = bloqueo, es un cambio de
// comportamiento aparte, no esta pieza.
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/invitados.dart';

void main() {
  group('G142 · diálogo Dar Plus de cortesía — días personalizados',
      () {
    test('qué acciones admiten días personalizados', () {
      expect(admiteDiasPersonalizadosLote('plus_cortesia'), isTrue);
      expect(admiteDiasPersonalizadosLote('vida_extender'), isTrue);
      // plus_quitar no lleva días: ni presets ni campo.
      expect(admiteDiasPersonalizadosLote('plus_quitar'), isFalse);
      expect(admiteDiasPersonalizadosLote('otra'), isFalse);
    });

    test('cortesía de 90 días: el personalizado manda sobre el preset',
        () {
      expect(
        diasEfectivosLote(
            accion: 'plus_cortesia', preset: 30, texto: '90'),
        90,
      );
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'plus_cortesia', texto: '90'),
        isFalse,
      );
    });

    test('bordes 1 y 365 válidos; 0 y 366 bloquean Confirmar', () {
      for (final d in const ['1', '365']) {
        expect(
          diasPersonalizadoInvalidoLote(
              accion: 'plus_cortesia', texto: d),
          isFalse,
          reason: '$d debe ser válido',
        );
        expect(
          diasEfectivosLote(
              accion: 'plus_cortesia', preset: 30, texto: d),
          int.parse(d),
        );
      }
      for (final d in const ['0', '366', '-5', '1000']) {
        expect(
          diasPersonalizadoInvalidoLote(
              accion: 'plus_cortesia', texto: d),
          isTrue,
          reason: '$d debe bloquear Confirmar',
        );
        // Inválido fuera de rango: cae al preset, nunca al
        // número fuera de rango.
        expect(
          diasEfectivosLote(
              accion: 'plus_cortesia', preset: 30, texto: d),
          30,
        );
      }
    });

    test('texto no numérico bloquea; vacío usa el preset (opcional)',
        () {
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'plus_cortesia', texto: 'abc'),
        isTrue,
      );
      expect(
        diasEfectivosLote(
            accion: 'plus_cortesia', preset: 30, texto: 'abc'),
        30,
      );
      // Vacío = preset, igual que en F3 (el campo es opcional).
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'plus_cortesia', texto: ''),
        isFalse,
      );
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'plus_cortesia', texto: '   '),
        isFalse,
      );
      expect(
        diasEfectivosLote(
            accion: 'plus_cortesia', preset: 15, texto: ''),
        15,
      );
    });

    test('los presets 15/30 siguen funcionando', () {
      // Sin texto personalizado, el efectivo ES el preset.
      expect(
        diasEfectivosLote(
            accion: 'plus_cortesia', preset: 15, texto: ''),
        15,
      );
      expect(
        diasEfectivosLote(
            accion: 'plus_cortesia', preset: 30, texto: ''),
        30,
      );
      // Y el personalizado válido manda sobre cualquiera.
      expect(
        diasEfectivosLote(
            accion: 'plus_cortesia', preset: 15, texto: '90'),
        90,
      );
    });

    test('espacios alrededor del número se toleran', () {
      expect(
        diasEfectivosLote(
            accion: 'plus_cortesia', preset: 30, texto: ' 90 '),
        90,
      );
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'plus_cortesia', texto: ' 90 '),
        isFalse,
      );
    });

    test('vida_extender no cambia (regresión F3)', () {
      expect(
        diasEfectivosLote(
            accion: 'vida_extender', preset: 30, texto: '90'),
        90,
      );
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'vida_extender', texto: '0'),
        isTrue,
      );
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'vida_extender', texto: ''),
        isFalse,
      );
    });

    test('plus_quitar ignora el campo aunque traiga basura', () {
      expect(
        diasEfectivosLote(
            accion: 'plus_quitar', preset: 30, texto: '90'),
        30,
      );
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'plus_quitar', texto: '0'),
        isFalse,
      );
      expect(
        diasPersonalizadoInvalidoLote(
            accion: 'plus_quitar', texto: 'abc'),
        isFalse,
      );
    });
  });

  group('G142 · RPC — cortesía de 90 días', () {
    test('el payload lleva p_dias=90 y el Plus queda hasta +90 días',
        () async {
      // Base 2026-12-01 + 90 días = 2027-03-01.
      const hasta = '2027-03-01T00:00:00Z';
      Map<String, dynamic>? vistos;
      final svc = InvitadosService(rpc: (nombre, params) async {
        vistos = params;
        expect(nombre, 'invitado_accion_lote');
        return {
          'ok': true,
          'accion': 'plus_cortesia',
          'aplicados': 1,
          'omitidos': 0,
          'fallidos': 0,
          'items': [
            {
              'id': 'a',
              'ok': true,
              'codigo': 'aplicada',
              'plus_hasta': hasta,
            },
          ],
        };
      });
      final res = await AccionLoteInvitados().ejecutar(
        svc,
        ids: const ['a'],
        accion: 'plus_cortesia',
        dias: 90,
        motivo: 'Cortesía G142',
      );
      expect(vistos?['p_accion'], 'plus_cortesia');
      expect(vistos?['p_dias'], 90);
      expect(vistos?['p_motivo'], 'Cortesía G142');
      expect(res.aplicados, 1);
      expect(res.items.single.plusHasta!.toUtc(), DateTime.utc(2027, 3, 1));
    });

    test('el historial registra la cortesía de 90 días', () {
      final d = InvitadoDetalle.fromJson({
        'invitado': {
          'id': 'a',
          'nombre': 'Ana',
          'telefono': '58112233',
          'estado': 'activo',
        },
        'plus': {
          'estado': 'activo',
          'activo': true,
          'desde': '2026-12-01T00:00:00Z',
          'hasta': '2027-03-01T00:00:00Z',
          'dias_restantes': 90,
          'origen': 'cortesia',
          'historial': [
            {
              'tipo': 'plus_cortesia',
              'fecha': '2026-12-01T00:00:00Z',
              'actor': 'jc@ironbody.gym',
              'motivo': 'Cortesía G142',
              'dias': 90,
              'hasta': '2027-03-01T00:00:00Z',
            },
          ],
        },
      });
      expect(d.plus!.activo, isTrue);
      expect(d.plus!.origen, 'cortesia');
      expect(d.plus!.hasta!.toUtc(), DateTime.utc(2027, 3, 1));
      final h = d.plus!.historial.single;
      expect(h.tipo, 'plus_cortesia');
      expect(h.dias, 90);
      expect(h.hasta!.toUtc(), DateTime.utc(2027, 3, 1));
      expect(h.motivo, 'Cortesía G142');
    });
  });
}
