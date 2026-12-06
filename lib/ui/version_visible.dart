/// 1.46 · G146-11 «Versión visible» — orden expresa de
/// Jc (2026-12-05 17:08): «es vital ponerle a cada app
/// para que aparezca discretamente su número de
/// versión en sus pantallas principales, así sé de un
/// vistazo qué versión estoy usando yo o cada
/// usuario. Incluso tocarlo puede llevar a la sección
/// de actualizaciones». Especificación común de las 4
/// apps: ~/workspace/cola-123/VERSION_VISIBLE.md (ley
/// de paridad: la misma pieza en las cuatro).
///
/// La pieza pinta `v{versión}` en pequeño y atenuado.
/// Nació al pie de la principal (1.46) y la corrección
/// de Jc del 2026-12-06 la subió a la ZONA SUPERIOR:
/// vive en la cabecera del marco, junto a la identidad
/// (tras el avatar y el nombre), visible al abrir, en
/// cualquier pilar (1.47 · G147-11; especificación
/// común corregida en VERSION_VISIBLE.md). La cifra
/// sale SIEMPRE de la versión real instalada —
/// [VersionApp], la fuente única de la casa que lee
/// `PackageInfo` — jamás de un texto escrito a mano:
/// al aplicarse un parche, el número cambia solo. El
/// toque abre la pantalla de Actualizaciones por la
/// puerta de siempre ([abrirActualizarApp], la misma
/// del menú de perfil). Sin servidor, sin sync, sin
/// estados: se pinta igual con o sin cuenta y con o
/// sin conexión; mientras la lectura del paquete no
/// aterriza no se pinta nada (ni un hueco reservado).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../version_app.dart';
import 'actualizar_app_screen.dart' show abrirActualizarApp;
import 'diseno.dart';

/// El texto de la pieza: `v` + la versión SIN el
/// número de build (p. ej. `2.0.0+200` → `v2.0.0`, el
/// formato de la especificación común). Cadena vacía
/// si aún no hay lectura: la pieza no pinta nada.
String textoVersionVisible(String versionInstalada) {
  final v = versionInstalada.split('+').first.trim();
  return v.isEmpty ? '' : 'v$v';
}

class PieVersionVisible extends StatelessWidget {
  const PieVersionVisible({super.key, this.escuchable, this.alTocar});

  /// La fuente de la versión. Por defecto, la de la
  /// casa ([VersionApp.escuchable], que lee el
  /// paquete instalado). Inyectable en tests: la
  /// caché de proceso de VersionApp se siembra una
  /// sola vez y no se puede re-sembrar por test.
  final ValueListenable<String?>? escuchable;

  /// La puerta de Actualizaciones al tocar. Por
  /// defecto, [abrirActualizarApp] — la misma puerta
  /// del menú de perfil y de Ajustes. Inyectable en
  /// tests.
  final VoidCallback? alTocar;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: escuchable ?? VersionApp.escuchable,
      builder: (context, version, _) {
        if (version == null) {
          // Como ConVersion: se dispara la lectura y
          // la cifra entra sola cuando aterrice.
          VersionApp.precargar();
          return const SizedBox.shrink();
        }
        final texto = textoVersionVisible(version);
        if (texto.isEmpty) return const SizedBox.shrink();
        // 1.47 (G147-11): sin Center — la pieza vive en
        // la fila de la cabecera, pegada a la identidad;
        // su ancho es el del propio texto.
        return InkWell(
          onTap: alTocar ??
              () => unawaited(abrirActualizarApp(context)),
          borderRadius: BorderRadius.circular(AppRadio.sm),
          child: Padding(
            // Área de toque razonable pese al tamaño
            // del texto (especificación común, punto 4).
            padding: const EdgeInsets.symmetric(
                horizontal: AppEspacio.sm, vertical: 6),
            child: Text(
              texto,
              style: AppTexto.metadato.copyWith(
                  color: AppColores.textoSecundario(context)),
            ),
          ),
        );
      },
    );
  }
}
