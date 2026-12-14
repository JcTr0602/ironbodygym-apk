/// 1.35 (UI-13): las duraciones de transición de lib/ui
/// salen de AppMovimiento. Los únicos `duration:` con
/// literal que quedan son períodos de bucle o la barra
/// ligada a la cuenta atrás real, comentados en su sitio.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('los tokens son los de la casa', () {
    expect(AppMovimiento.corta.inMilliseconds, 150);
    // 1.45 (F-03, decisión de Jc 2026-12-04): el ritmo
    // de rutas de la familia se unifica en ~240 ms con
    // la forma de las hermanas (antes 220).
    expect(AppMovimiento.media.inMilliseconds, 240);
    expect(AppMovimiento.larga.inMilliseconds, 300);
    // Corrección de la reconciliación: el desplazamiento
    // deliberado a un bloque lejano (450 ms) ganó token.
    expect(AppMovimiento.desplazamiento.inMilliseconds, 450);
  });

  test('contrato: las transiciones migradas usan el token '
      'y los literales restantes son los documentados', () {
    String leer(String f) => File(f).readAsStringSync();
    // E1-G3: en la ficha el token larga ya no va tras un
    // `duration:` literal — vive como la duración del
    // desplazamiento programado (durDesplazar, resuelta
    // con el ternario de movimiento reducido).
    expect(leer('lib/ui/ficha.dart'),
        contains('AppMovimiento.larga'));
    // La media de la ficha ya no va tras un `duration:`
    // literal: vive resuelta (ternario de movimiento
    // reducido / AppMovimiento.resuelta). Se busca el
    // token y la vía resuelta, como en marco.dart.
    expect(leer('lib/ui/ficha.dart'),
        contains('AppMovimiento.media'));
    expect(leer('lib/ui/ficha.dart'),
        contains('AppMovimiento.resuelta('));
    expect(leer('lib/ui/listas.dart'),
        contains('duration: AppMovimiento.larga'));
    expect(leer('lib/ui/login.dart'),
        contains('duration: AppMovimiento.larga'));
    // Corrección de la reconciliación (§3.4): la cabecera
    // nueva de marco.dart (rediseño de la fase 4) usa los
    // tokens `media` (el nombre que se pliega) y `corta`
    // (la pastilla del pilar) — la expectativa vieja pedía
    // `larga`, que ya no vive en el archivo. (En ambos
    // sitios el token va en la línea siguiente a
    // `duration:`, tras el ternario de animaciones
    // reducidas: se busca el token, no la línea entera.)
    expect(leer('lib/ui/marco.dart'), contains('AppMovimiento.media'));
    expect(leer('lib/ui/marco.dart'), contains('AppMovimiento.corta'));
    expect(leer('lib/ui/marco.dart'),
        isNot(contains('AppMovimiento.larga')));
    // Corrección de la reconciliación (§3.4): los cuatro
    // literales que la fase 4 dejó en home.dart (M-4/M-7)
    // pasaron a tokens.
    expect(leer('lib/ui/home.dart'),
        contains('duration: AppMovimiento.media'));
    // E1-G3: la principal 1.39 jubiló las transiciones
    // larga/desplazamiento de home.dart (su única
    // duración viva es la media de arriba); los pines de
    // aquellas dos salen con su cita, no en silencio.
    expect(leer('lib/ui/invitados.dart'),
        contains('duration: AppMovimiento.media'));
    // E1-G3: historial_ventas consume el token por la
    // vía resuelta (movimiento reducido), no literal.
    expect(leer('lib/ui/historial_ventas.dart'),
        contains('AppMovimiento.resuelta(context, '
            'AppMovimiento.larga)'));
    expect(leer('lib/ui/servicios_historial.dart'),
        contains('duration: AppMovimiento.larga'));
    // Los SEIS literales supervivientes, todos con su
    // comentario de UI-13 en el sitio. widgets.dart lleva
    // DOS giros con el mismo período (el del banner y el
    // del icono de la cabecera, este último documentado
    // como sexto superviviente en la corrección de la
    // reconciliación, §3.4).
    const supervivientes = {
      'lib/ui/confirmacion_cobro.dart': 'milliseconds: 950',
      'lib/ui/panel_modulos.dart': 'milliseconds: 1350',

      'lib/ui/widgets.dart': 'seconds: 2',
      // E1-G3: un superviviente más, con su comentario
      // UI-13 en el sitio — el retorno de la cabecera de
      // la ficha (250 ms, no es un token). El segundo
      // pulso del esqueleto (el mismo 1200 documentado,
      // en su otra clase) salió en la 1.45: F-09/F-11
      // dejaron AMBOS controladores del esqueleto con el
      // token AppMovimiento.pulso (~/ 2 con reverse), sin
      // un solo literal en skeleton.dart.
      'lib/ui/ficha.dart': 'milliseconds: 250',
      // 1.42 INV-BANDEJA (D4): el desplazamiento al
      // reporte destacado de la bandeja, 350 ms con su
      // comentario UI-13 en el sitio.
      'lib/ui/reportes_plus.dart': 'milliseconds: 350',
      // 1.47 (G147-02): el giro del anillo
      // indeterminado de la pieza común §6, 1400 ms
      // con su comentario UI-13 en el sitio — es
      // constante de la pieza portable, igual en las
      // cuatro apps, no un token de la casa.
      'lib/ui/tarjeta_descarga_heroe.dart': 'milliseconds: 1400',
    };
    supervivientes.forEach((f, lit) {
      final src = leer(f);
      expect(src, contains(lit), reason: f);
      expect(src, contains('UI-13'), reason: f);
    });
    // suplementos salió del mapa: su «900» ya no es una
    // duración literal sino el cómputo del tick numérico
    // del pulso (Timer.periodic de 50 ms y triángulo
    // t < 900 ? t/900), documentado en su comentario.
    final sup = leer('lib/ui/suplementos.dart');
    expect(sup, contains('Timer.periodic'));
    expect(sup, contains('t < 900 ? t / 900'));
    expect(sup, isNot(contains('milliseconds: 900')));
    expect(
        'duration: const Duration(seconds: 2)'
            .allMatches(leer('lib/ui/widgets.dart'))
            .length,
        2,
        reason: 'los dos giros documentados de widgets.dart');
    // Y ningún otro duration: con literal en lib/ui.
    // E1-G3: el censo sube a 8 con los dos supervivientes
    // documentados de arriba (ficha 250 y el segundo
    // pulso de skeleton) — cada literal del censo tiene
    // su comentario UI-13 en el sitio o su entrada en el
    // mapa de supervivientes.
    // 1.42: el censo sube a 9 con el superviviente de la
    // bandeja (350 ms, D4) del mapa de arriba.
    // 1.45: el censo baja a 7 — F-09/F-11 tokenizaron
    // los dos pulsos del esqueleto (fuera los dos
    // literales de 1200 de skeleton.dart).
    // 1.47: el censo sube a 8 con el superviviente
    // documentado de la pieza común §6 (el giro del
    // anillo, 1400 ms, en el mapa de arriba).
    // 1.50 (P150-C): el censo baja a 7 — los dos
    // ensureVisible de 300 ms sin token (indice_secciones
    // B8a-07 y ajustes B8b-09) se tokenizaron a
    // AppMovimiento.larga, que vale esos mismos 300 ms.
    var total = 0;
    for (final e in Directory('lib/ui').listSync()) {
      if (e is File && e.path.endsWith('.dart')) {
        total += 'duration: const Duration'
            .allMatches(e.readAsStringSync())
            .length;
      }
    }
    expect(total, 7);
  });
}
