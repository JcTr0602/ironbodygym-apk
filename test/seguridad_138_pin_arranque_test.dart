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
///   se esperan en orden. Ningún otro
///   addPostFrameCallback puede reaparecer en el
///   archivo con un diálogo suelto.
/// - P2-B2: la cadena de la curación va guardada con
///   try/catch y rastro en la bitácora.
///
/// 1.39 (Argón H-04): el ORDEN de la secuencia cambió
/// por veredicto adjudicado — el candado (revisión de
/// bloqueo, solo local) ABRE la serie y la presentación
/// de la curación pasa a después de permisos/cierres.
/// Este contrato fija el orden nuevo; el comportamiento
/// (velo, PIN primero, sello en la ventana) se prueba
/// sobre la cáscara real en
/// seguridad_139_pin_arranque_test.dart.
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

    test('la secuencia espera los pasos en orden '
        '(H-04: el candado abre)', () {
      final inicio =
          fuente.indexOf('Future<void> _dialogosDeArranque()');
      expect(inicio, greaterThan(-1));
      final cuerpo = fuente.substring(inicio, inicio + 4000);
      // La secuencia conserva el orden H-04, pero cada
      // paso (salvo el candado que abre) se espera vía el
      // envoltorio _pasoArranque('nombre', paso) que
      // nombra y guarda cada paso: se fijan esas llamadas.
      const pasos = [
        'await _arranqueBloqueo()',
        "_pasoArranque('permisos', _verificarPermisos)",
        "_pasoArranque('cierres_auto', _verificarCierresAuto)",
        "_pasoArranque('curacion', _presentarCuracionPendiente)",
        "_pasoArranque('avisos_dueno', _mostrarAvisosDueno)",
        "_pasoArranque('foto_recuperada', _ofrecerFotoRecuperada)",
        'mostrarNovedadesSiHay(context)',
      ];
      var anterior = -1;
      for (final paso in pasos) {
        final pos = cuerpo.indexOf(paso);
        expect(pos, greaterThan(anterior),
            reason: '«$paso» va en su sitio de la secuencia');
        anterior = pos;
      }
      // Y cada paso va ESPERADO: el candado con su await
      // directo y los demás dentro de su await
      // _pasoArranque (≥6 llamadas esperadas).
      expect(cuerpo.contains('await _arranqueBloqueo()'), isTrue);
      expect('await _pasoArranque('.allMatches(cuerpo).length,
          greaterThanOrEqualTo(6),
          reason: 'los seis pasos restantes se esperan '
              'vía _pasoArranque');
      expect(cuerpo.contains('_mostrandoDialogoSuspendido'),
          isTrue,
          reason: 'con el diálogo de suspensión en '
              'pantalla no se presenta nada más');
      expect(cuerpo.contains('_veloArranque = false'), isTrue,
          reason: 'tras la revisión de bloqueo la '
              'secuencia levanta el velo del arranque');
    });

    test('el paso del candado es solo la revisión local '
        'de bloqueo al abrir', () {
      final inicio =
          fuente.indexOf('Future<void> _arranqueBloqueo()');
      expect(inicio, greaterThan(-1));
      final cuerpo = fuente.substring(inicio, inicio + 1200);
      expect(
          cuerpo.contains(
              'await _revisarBloqueo(alAbrir: true)'),
          isTrue,
          reason: 'el candado del arranque es la revisión '
              'de siempre, sin red por delante');
      expect(cuerpo.contains('mostrarCrearPinTrasCuracion'),
          isFalse,
          reason: 'la presentación de la curación ya no '
              'vive pegada a la revisión (H-04)');
    });
  });

  group('P2-B2 · la curación del arranque va guardada', () {
    test('_presentarCuracionPendiente tiene try/catch con '
        'rastro', () {
      final inicio = fuente
          .indexOf('Future<void> _presentarCuracionPendiente()');
      expect(inicio, greaterThan(-1));
      final cuerpo = fuente.substring(inicio, inicio + 1600);
      expect(cuerpo.contains('try {'), isTrue);
      expect(cuerpo.contains('arranque_curacion_fallo'), isTrue,
          reason: 'el fallo queda en la bitácora, no como '
              'error asíncrono sin rastro');
      expect(cuerpo.contains('mostrarCrearPinTrasCuracion'),
          isTrue,
          reason: 'la presentación sigue siendo la de la '
              'casa, solo cambia su sitio en la secuencia');
    });
  });
}
