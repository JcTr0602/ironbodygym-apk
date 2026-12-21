// 20×20 T5 · Grupo 6 (adelantos-nomina) — nadie pide,
// aprueba ni registra un adelanto sobre datos inventados
// ni hacia una gaveta sin destino: estado y monto no se
// inventan, el duplicado se avisa, el destino forzado se
// nombra y la gaveta es solo de personas identificadas.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/bloque3.dart';
import 'package:ironbody_gym/ui/nomina.dart';

String _src(String ruta) => File(ruta).readAsStringSync();

void main() {
  group('M01-07 · estado y monto no se inventan', () {
    test('un estado desconocido o ausente no se etiqueta «Pendiente»', () {
      expect(etiquetaEstadoSolicitud('pendiente'), 'Pendiente');
      expect(etiquetaEstadoSolicitud(''), 'Sin estado');
      expect(etiquetaEstadoSolicitud('congelada'), 'Sin estado');
    });

    test('fromMirror: estado ausente queda vacío y monto ilegible marcado',
        () {
      final sin = SolicitudAdelanto.fromMirror(const {
        'id': '1',
        'monto': 'no-es-numero',
        'motivo': 'x',
      });
      expect(sin.estado, '');
      expect(sin.montoLegible, isFalse);
      expect(sin.montoValido, isFalse);
      final bien = SolicitudAdelanto.fromMirror(const {
        'id': '2',
        'monto': 500,
        'motivo': 'x',
        'estado': 'pendiente',
      });
      expect(bien.estado, 'pendiente');
      expect(bien.montoLegible, isTrue);
      expect(bien.montoValido, isTrue);
    });
  });

  group('M01-08/09/10 · desenlaces que se dicen', () {
    final b = _src('lib/bloque3.dart');
    final mi = _src('lib/ui/mi_nomina.dart');
    final sol = _src('lib/ui/solicitudes_adelanto.dart');

    test('M01-08: pedir devuelve el desenlace y la UI avisa la duplicada',
        () {
      expect(b.contains('enum ResultadoPedirAdelanto'), isTrue);
      expect(b.contains('return ResultadoPedirAdelanto.duplicada;'),
          isTrue);
      expect(mi.contains('Ya tienes una solicitud idéntica'), isTrue);
    });

    test('M01-09: el forzado se detecta y el acuse lo nombra', () {
      expect(
          destinoFueForzadoF3(
              metodo: 'transferencia', destino: 'pendiente'),
          isTrue);
      expect(
          destinoFueForzadoF3(metodo: 'efectivo', destino: 'pendiente'),
          isFalse);
      expect(
          destinoFueForzadoF3(
              metodo: 'transferencia', destino: 'nomina'),
          isFalse);
      expect(sol.contains('Destino ajustado: por transferencia'),
          isTrue);
    });

    test('M01-10: el fallo de lectura del overlay se señala', () {
      expect(b.contains('bool resolucionesNoLeidas = false;'), isTrue);
      expect(b.contains('resolucionesNoLeidas = true;'), isTrue);
      expect(sol.contains('_resolucionesNoLeidas'), isTrue);
      expect(sol.contains('No se pudieron leer las decisiones locales'),
          isTrue);
    });
  });

  group('S08-105 · «Por decidir» y el tinte son solo de lo accionable', () {
    final sol = _src('lib/ui/solicitudes_adelanto.dart');

    test('hay un predicado único y la cabecera lo usa', () {
      expect(sol.contains('bool _esAccionable(SolicitudAdelanto s)'),
          isTrue);
      expect(sol.contains('_lista.where(_esAccionable)'), isTrue);
      expect(sol.contains('color: accionable'), isTrue);
    });
  });

  group('S08-32/36/38/39/41 · gavetas y destinos identificados', () {
    final n = _src('lib/ui/nomina.dart');

    test('S08-32/36: las gavetas se filtran por telegramId', () {
      expect(n.contains('entradasConTid'), isTrue);
      expect(n.contains('if (e.value.telegramId != null)'), isTrue);
      expect(n.contains('gavetaInicialReg'), isTrue);
    });

    test('S08-39: la gaveta del diálogo nace validada y el null conserva',
        () {
      expect(
          n.contains(
              'widget.gavetas.any((g) => g.username == widget.gavetaInicial)'),
          isTrue);
      expect(n.contains('_gaveta = v ?? _gaveta'), isTrue);
    });

    test('S08-38: un destino de bono inválido no cae a «Ambos»', () {
      expect(n.contains('late String? _entrenador'), isTrue);
      expect(n.contains('String? _destinoValido(String? v)'), isTrue);
      expect(n.contains('_entrenador = v ?? _entrenador'), isTrue);
    });

    test('S08-41: el restante tras el adelanto se calcula y se enseña',
        () {
      expect(
          textoRestanteTrasAdelanto(monto: 0, nominaAcumulada: 1000),
          isNull);
      expect(
          textoRestanteTrasAdelanto(monto: 400, nominaAcumulada: 1000),
          contains('quedarían'));
      expect(
          textoRestanteTrasAdelanto(monto: 1400, nominaAcumulada: 1000),
          contains('deuda'));
    });
  });

  group('S08-56 · las solicitudes se etiquetan al mirar otro mes', () {
    test('Mi Nómina declara que la bandeja no se filtra por mes', () {
      final mi = _src('lib/ui/mi_nomina.dart');
      expect(mi.contains('Las solicitudes no se filtran por mes'),
          isTrue);
      expect(mi.contains('importe sin leer'), isTrue);
    });
  });
}
