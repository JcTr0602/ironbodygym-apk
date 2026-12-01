/// 1.41 · Cazadores de las correcciones del pase Neon
/// N141-03 (Mostrador), adjudicadas en ADJ_N141-03:
/// -01 las claves de «recogido sin aplicar» fuera del
///     roster (bloqueado/de baja con exceso vivo) tienen
///     fila huérfana en el panel: su dinero no
///     desaparece de la foto ni del total.
/// -02 la guarda de banda vacía mira el panel entero
///     (!_recogidasPanel.isEmpty): paridad 1:1 entre la
///     guarda y la fuente que pinta.
/// -03 la frescura sale del reparto flex de la segunda
///     línea (el turno es el único hijo flex) y su
///     padding izquierdo solo existe con turno delante.
/// -04 el aire superior de hoy-accion vuelve a depender
///     solo de accionVisible (M1-08): nada de hueco
///     muerto cuando hay dinero y el día está limpio.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/home.dart'
    show filasRecogidasPanel, tidsSinAplicarFueraDeRoster;

void main() {
  group('N141-03-01 · filas huérfanas del panel', () {
    test('las claves fuera del roster se detectan en '
        'ambas monedas, sin duplicar', () {
      final h = tidsSinAplicarFueraDeRoster(
        enRoster: const [1, 2],
        sinAplicarCup: const {2: 100.0, 9: 4000.0},
        sinAplicarUsd: const {9: 10.0, 7: 25.0},
      );
      expect(h.length, 2);
      expect(h, containsAll(<int>[9, 7]),
          reason: 'el bloqueado (9) y el de baja (7) no '
              'pueden caer del panel');
    });

    test('sin claves fuera del roster, no hay huérfanas',
        () {
      expect(
          tidsSinAplicarFueraDeRoster(
            enRoster: const [1],
            sinAplicarCup: const {1: 500.0},
            sinAplicarUsd: const {},
          ),
          isEmpty);
    });

    test('la huérfana resuelta tiene su fila con el '
        'exceso, aunque su pendiente del roster sea 0',
        () {
      final filas = filasRecogidasPanel(
        opciones: [
          (telegramId: 1, nombre: 'Duany', pendiente: 0.0),
          // La opción huérfana que resuelve
          // cargarOpcionesHuerfanasRecogida.
          (telegramId: 9, nombre: 'Bloqueado', pendiente: 0.0),
        ],
        pendienteUsdPorTid: const {},
        sinAplicarCup: const {9: 4000.0},
        sinAplicarUsd: const {},
      );
      expect(filas.length, 1);
      expect(filas.single.telegramId, 9);
      expect(filas.single.sinAplicarCup, 4000);
    });

    test('contrato de fuente: la carga del panel pide '
        'las huérfanas y consulta su USD', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      final i = home.indexOf('Future<void> _cargarRecogidasPanel()');
      final j = home.indexOf('Future<void> _cargarBuzonDueno()');
      expect(i, greaterThanOrEqualTo(0));
      expect(j, greaterThan(i));
      final carga = home.substring(i, j);
      expect(carga, contains('tidsSinAplicarFueraDeRoster('));
      expect(carga, contains('cargarOpcionesHuerfanasRecogida('));
      expect(carga, contains('for (final o in opcionesPanel)'),
          reason: 'el pendienteEntregaUsd se consulta '
              'también para las huérfanas, no solo para '
              'el roster');
      final recogida =
          File('lib/ui/recogida.dart').readAsStringSync();
      expect(recogida, contains('cargarOpcionesHuerfanasRecogida'),
          reason: 'la resolución vive junto a las demás '
              'fuentes de la foto');
    });
  });

  group('N141-03-02 · la guarda de la banda y su fuente', () {
    test('contrato de fuente: _bandaDineroVacia mira el '
        'panel entero, no solo el sin-aplicar', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      final i = home.indexOf('bool get _bandaDineroVacia');
      expect(i, greaterThanOrEqualTo(0));
      final guarda = home.substring(i, home.indexOf(';', i));
      expect(guarda, contains('_recogidasPanel.isEmpty'),
          reason: 'una fila que nace del «en mano» (la '
              'venta de servicio aún en cola) también es '
              'contenido: la banda no puede esconderse '
              'con filas reales');
      expect(guarda, isNot(contains('sinAplicarCup > 0.01')),
          reason: 'el término parcial viejo dejaba fuera '
              'enManoCup/enManoUsd');
    });
  });

  group('N141-03-03 · la frescura fuera del reparto flex', () {
    test('contrato de fuente: el turno es el único hijo '
        'flex de la segunda línea', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      expect(home,
          contains('Widget _frescuraContexto({bool conTurno = false})'));
      expect(
          home,
          contains('_frescuraContexto(\n'
              '                                conTurno:'),
          reason: 'junto al turno, la frescura se monta '
              'sin Flexible y con su aire condicionado');
      expect(home, contains('Flexible(child: _frescuraContexto())'),
          reason: 'la guarda de escala extrema de la '
              '1.36 sobrevive en la rama sin línea de '
              'contexto');
      final i = home.indexOf('Widget _frescuraContexto({bool');
      final cuerpo = home.substring(i, home.indexOf('\n  }', i));
      expect(cuerpo, isNot(contains('Flexible(')),
          reason: 'la frescura ya no nace envuelta en '
              'Flexible: no compite 1:1 con el turno');
      expect(cuerpo,
          contains("left: conTurno ? AppEspacio.sm : 0"),
          reason: 'sin turno delante, la frescura no '
              'arrastra el desplazamiento de AppEspacio.sm');
    });

    // Réplica fiel de la estructura NUEVA de la segunda
    // línea (mismo método que la adjudicación: estilos
    // reales de la casa; la fuente del arnés dibuja cada
    // glifo a ~fontSize dp, así que lo que se mide es el
    // mecanismo, no las anchuras de campo).
    testWidgets('el turno ya no topa al 50 %: con la '
        'frescura a su intrínseco, la frase cabe', (t) async {
      const turno = 'Turno de Gabriel hasta las 12:00';
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 732,
            child: Row(
              children: [
                Flexible(
                  child: Text(turno,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.metadato),
                ),
                Padding(
                  padding: EdgeInsets.only(left: AppEspacio.sm),
                  child: Text('act. 14:43',
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: AppTexto.metadato),
                ),
              ],
            ),
          ),
        ),
      ));
      final parrafo =
          t.renderObject<RenderParagraph>(find.text(turno));
      expect(parrafo.size.width, greaterThan(366),
          reason: 'con el reparto 1:1 el turno topaba a '
              '366 (el 50 % de 732) y se truncaba sobrando '
              'espacio');
      expect(parrafo.didExceedMaxLines, isFalse,
          reason: 'la frase del turno cabe entera junto a '
              'la frescura');
    });

    testWidgets('sin turno, la frescura abre alineada '
        'con la fecha (sin el desplazamiento de 8 dp)',
        (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('sábado 14 de noviembre',
                  style: AppTexto.secundario),
              Row(
                children: [
                  Padding(
                    padding: EdgeInsets.only(left: 0),
                    child: Text('act. 14:43',
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: AppTexto.metadato),
                  ),
                ],
              ),
            ],
          ),
        ),
      ));
      expect(t.getTopLeft(find.text('act. 14:43')).dx,
          t.getTopLeft(find.text('sábado 14 de noviembre')).dx);
    });
  });

  group('N141-03-04 · el aire de hoy-accion es M1-08', () {
    test('contrato de fuente: el padding superior del '
        'slot depende solo de accionVisible', () {
      final home = File('lib/ui/home.dart').readAsStringSync();
      final i = home.indexOf("ValueKey('hoy-accion')");
      expect(i, greaterThanOrEqualTo(0));
      final slot = home.substring(i, i + 1200);
      expect(slot, contains('accionVisible ? AppEspacio.md : 0'),
          reason: 'sin nada visible en el bloque, el '
              'aire es 0 aunque haya dinero delante');
      expect(slot, isNot(contains('hayDinero || accionVisible')),
          reason: 'la forma con hayDinero insertaba '
              '12 dp de hueco muerto sobre un bloque '
              'invisible');
    });
  });
}
