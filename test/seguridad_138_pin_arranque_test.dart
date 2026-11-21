/// 1.38 — ARGON-138 P2-M2/P2-B2: el arranque de Home,
/// fijado por contrato de fuente.
///
/// La Home ensamblada no se monta en el arnés de la
/// casa (limitación preexistente adjudicada, la misma
/// de la Pieza 1), así que la serialización de los
/// diálogos de arranque se fija donde vive: en el
/// fuente de home.dart.
///
/// - P2-M2: initState engancha UNA sola secuencia tras
///   el primer frame (_dialogosDeArranque) y los pasos
///   se esperan en orden: permisos → cierres
///   automáticos → bloqueo/curación → avisos → foto
///   recuperada → «Lo Nuevo». Ningún otro
///   addPostFrameCallback puede reaparecer en el
///   archivo con un diálogo suelto.
/// - P2-B2: la cadena de la curación va guardada con
///   try/catch y rastro en la bitácora.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final fuente = File('lib/ui/home.dart').readAsStringSync();

  group('P2-M2 · diálogos de arranque en serie', () {
    test('un solo addPostFrameCallback en todo home.dart: '
        'el de la secuencia', () {
      final veces =
          'addPostFrameCallback'.allMatches(fuente).length;
      expect(veces, 1,
          reason: 'cada diálogo de arranque que vuelve a '
              'su propio post-frame reabre la pila de '
              'diálogos del primer arranque en frío');
      final pos = fuente.indexOf('addPostFrameCallback');
      final trozo = fuente.substring(pos, pos + 200);
      expect(trozo.contains('_dialogosDeArranque'), isTrue,
          reason: 'el único post-frame engancha la '
              'secuencia serie');
    });

    test('la secuencia espera los pasos en orden', () {
      final inicio =
          fuente.indexOf('Future<void> _dialogosDeArranque()');
      expect(inicio, greaterThan(-1));
      final cuerpo = fuente.substring(inicio, inicio + 2400);
      const pasos = [
        '_verificarPermisos()',
        '_verificarCierresAuto()',
        '_arranqueBloqueoYCuracion()',
        '_mostrarAvisosDueno()',
        '_ofrecerFotoRecuperada()',
        'mostrarNovedadesSiHay(context)',
      ];
      var anterior = -1;
      for (final paso in pasos) {
        final pos = cuerpo.indexOf('await $paso');
        expect(pos, greaterThan(anterior),
            reason: '«$paso» va esperado y en su sitio de '
                'la secuencia');
        anterior = pos;
      }
      expect(cuerpo.contains('_mostrandoDialogoSuspendido'),
          isTrue,
          reason: 'con el diálogo de suspensión en '
              'pantalla no se presenta nada más');
    });
  });

  group('P2-B2 · la curación del arranque va guardada', () {
    test('_arranqueBloqueoYCuracion tiene try/catch con '
        'rastro', () {
      final inicio = fuente
          .indexOf('Future<void> _arranqueBloqueoYCuracion()');
      expect(inicio, greaterThan(-1));
      final cuerpo = fuente.substring(inicio, inicio + 1600);
      expect(cuerpo.contains('try {'), isTrue);
      expect(cuerpo.contains('arranque_curacion_fallo'), isTrue,
          reason: 'el fallo queda en la bitácora, no como '
              'error asíncrono sin rastro');
    });
  });
}
