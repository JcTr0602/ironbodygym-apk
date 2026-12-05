/// H-B1 (1.36): widgets/gráficos/hoja —
/// 136-364, 136-365, 136-367, 136-369, 136-376, 136-381,
/// 136-385, 136-388, 136-391, 136-398, 136-399, 136-403,
/// 136-406.
///
/// Fuente: cola-123/hy4_ui_135_08/cruce/ENRUTADOS.md.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/grafico_metrica.dart';
import 'package:ironbody_gym/ui/skeleton.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  testWidgets('136-391 · un solo punto se dice con su valor', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: AppTema.sol(),
      home: Scaffold(
        body: GraficoMetricaGestion(
          titulo: 'Peso',
          unidad: 'kg',
          puntos: [PuntoSerie(DateTime(2026, 11, 10), 80.5)],
        ),
      ),
    ));
    expect(find.textContaining('Una sola medición por ahora'), findsOneWidget);
    expect(find.textContaining('80.5 kg'), findsOneWidget);
  });

  testWidgets('136-399 · la ayuda invita a tocar o arrastrar', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: AppTema.sol(),
      home: Scaffold(
        body: GraficoMetricaGestion(
          titulo: 'Peso',
          unidad: 'kg',
          puntos: [
            PuntoSerie(DateTime(2026, 11, 1), 80),
            PuntoSerie(DateTime(2026, 11, 10), 81),
          ],
        ),
      ),
    ));
    expect(find.text('Toca o arrastra para explorar.'), findsOneWidget);
  });

  testWidgets('136-369 · la lista comparte UN solo pulso', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: AppTema.sol(),
      home: const Scaffold(body: SkeletonLista(items: 3)),
    ));
    // Un único grupo (un controlador) para toda la lista…
    expect(find.byType(GrupoEsqueleto), findsOneWidget);
    // …y ninguna línea con pulso propio. Hasta la 1.44 se
    // verificaba por las FadeTransition que colgaban de la
    // misma animación; la 1.45 (F-11) retiró FadeTransition
    // del esqueleto (un saveLayer por línea y doble
    // atenuación): ahora cada bloque pinta su color
    // interpolado con un AnimatedBuilder y TODOS escuchan
    // la MISMA animación del grupo (PulsoEsqueleto).
    expect(
        find.descendant(
            of: find.byType(SkeletonLista),
            matching: find.byType(FadeTransition)),
        findsNothing,
        reason: 'F-11: el esqueleto ya no usa FadeTransition');
    final oyentes = t
        .widgetList<AnimatedBuilder>(find.descendant(
            of: find.byType(SkeletonLista),
            matching: find.byType(AnimatedBuilder)))
        .toList();
    expect(oyentes.length, greaterThan(3));
    final anim = oyentes.first.animation;
    for (final o in oyentes) {
      expect(identical(o.animation, anim), isTrue,
          reason: 'todos los bloques comparten la animación');
    }
  });

  group('contratos de fuente', () {
    test('136-364/365/367 · SyncBanner por variante', () {
      final s = _src('lib/ui/widgets.dart');
      // 1.38 (integración): G10 rehízo el banner — el error
      // ya no se despliega dentro de la banda (fuera
      // _expandidoError): la banda es una tira compacta y el
      // detalle vive en RepararSyncScreen, a un toque. El
      // despliegue de pendientes sí se conserva.
      expect(s, isNot(contains('_expandidoError')),
          reason: 'G10: el error no se despliega en la banda; '
              'su detalle vive en RepararSyncScreen');
      expect(s, contains('RepararSyncScreen'));
      expect(s, contains('_expandidoPendientes'));
      expect(s, isNot(contains('bool _expandido = false;')));
      expect(s, contains('color.withValues(alpha: 0.10)'));
      // El porcentaje ya no se pinta con el color del estado.
      expect(s, isNot(contains(".copyWith(color: color)),\n                      if (!enProgreso)")));
    });
    test('136-376/381/385 · AvatarEntrenador', () {
      final s = _src('lib/ui/avatar_entrenador.dart');
      expect(s, contains('if (mapa.isEmpty) _mapaFut = null;'));
      expect(s, contains('invalidarMapa'));
      expect(s, contains('AnimatedSwitcher('));
      expect(s, contains("ValueKey('avatar-respaldo')"));
    });
    test('136-388 · la cabecera de tarjeta sin imagen '
        '(1.41-12)', () {
      // Contrato original: la cabecera pintaba una imagen
      // con su errorBuilder. La pieza 1.41-12 (veredicto
      // de campo de Jc 2026-11-30: «esa foto del rayo no
      // es el logo del gym») RETIRA la imagen de la
      // cabecera — queda solo el wordmark en texto — y el
      // contrato se reescribe: sin rastro del arte del
      // rayo y con el wordmark presente.
      final s = _src('lib/ui/tarjeta_imagen.dart');
      // Sin REFERENCIA al recurso (el comentario histórico
      // que nombra el archivo no es una referencia).
      expect(s.contains('assets/arte_marca_rayo'), isFalse);
      expect(s.contains('IRON BODY GYM'), isTrue);
    });
    test('136-398 · Tacto al elegir punto', () {
      expect(_src('lib/ui/grafico_metrica.dart'),
          contains('Tacto.seleccion();'));
    });
    test('136-403/406 · HojaAccion con viewInsets y onDrag', () {
      final s = _src('lib/ui/hoja_accion.dart');
      expect(s, contains('useSafeArea: true'));
      expect(s,
          contains('ScrollViewKeyboardDismissBehavior.onDrag'));
      expect(s, contains('viewInsets.bottom),\n      child: ConstrainedBox('));
    });
  });
}
