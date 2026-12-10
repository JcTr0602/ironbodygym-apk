// P-GES-68: puerta del Publicador con tres desenlaces y
// estado efectivo de avisos a entrenadores (con el visto
// centinela fuera de «Visto por»).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/ui/publicador.dart';

void main() {
  group('P-GES-68 puertaPublicador', () {
    test('sin sesión → sesión sin resolver (no «sin permiso»)', () {
      expect(puertaPublicador(haySesion: false, esDueno: false),
          PuertaPublicador.sesionSinResolver);
      expect(puertaPublicador(haySesion: false, esDueno: true),
          PuertaPublicador.sesionSinResolver);
    });

    test('con sesión y dueño → ok; sin ser dueño → sin permiso', () {
      expect(puertaPublicador(haySesion: true, esDueno: true),
          PuertaPublicador.ok);
      expect(puertaPublicador(haySesion: true, esDueno: false),
          PuertaPublicador.sinPermiso);
    });
  });

  group('P-GES-68 estadoEfectivoAviso', () {
    test('op pendiente manda: encolado aunque esté en el espejo', () {
      expect(
          estadoEfectivoAviso(enEspejo: true, opPendiente: true),
          EstadoEfectivoAviso.encolado);
    });

    test('en espejo sin op → enviado; ni espejo ni op → sin confirmar',
        () {
      expect(
          estadoEfectivoAviso(enEspejo: true, opPendiente: false),
          EstadoEfectivoAviso.enviado);
      expect(
          estadoEfectivoAviso(enEspejo: false, opPendiente: false),
          EstadoEfectivoAviso.sinConfirmar);
      for (final e in EstadoEfectivoAviso.values) {
        expect(e.palabra.trim(), isNotEmpty);
      }
    });

    test('avisoTieneOpPendiente cruza tipo y el id del payload', () {
      final ops = [
        {
          'tipo': kTipoOpUpsertAvisoEntrenador,
          'payload': jsonEncode({'id': 'a-1', 'titulo': 'X'}),
        },
        {
          'tipo': 'otra_op',
          'payload': jsonEncode({'id': 'a-2'}),
        },
      ];
      expect(avisoTieneOpPendiente(ops, 'a-1'), isTrue);
      expect(avisoTieneOpPendiente(ops, 'a-2'), isFalse);
      expect(avisoTieneOpPendiente(ops, ''), isFalse);
    });
  });

  group('P-GES-68 visto centinela', () {
    final avisoTodos = AvisoEntrenador(
      id: 'a-1',
      titulo: 'T',
      mensaje: 'M',
    );

    test('la fila centinela (id 0, sin nombre) no cuenta como visto',
        () {
      const centinela = VistoAviso(avisoId: 'a-1', telegramId: 0);
      expect(vistoEsIdentificable(centinela), isFalse);
      expect(textoVistoPor(avisoTodos, const [centinela]),
          'Aún no lo vio nadie');
    });

    test('un visto real sigue apareciendo con su nombre', () {
      const duany = VistoAviso(
        avisoId: 'a-1',
        telegramId: 969869611,
        vistoEn: '2026-11-08T07:42:00',
      );
      expect(vistoEsIdentificable(duany), isTrue);
      final texto = textoVistoPor(avisoTodos, const [duany]);
      expect(texto, contains('Duany'));
      expect(texto, contains('falta Gabriel'));
    });
  });
}
