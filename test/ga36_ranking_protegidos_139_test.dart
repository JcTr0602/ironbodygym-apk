/// 1.39 · G-A-36 (ALTA, ROL): el Ranking de Servicios cargaba
/// TODAS las ventas y TODOS los nombres sin filtro de
/// protegidos: con el permiso `can_ver_ranking_servicios`,
/// un entrenador veía al cliente protegido nombrado, en su
/// posición del podio, con su gasto y su consumo. Era la
/// tercera puerta que el arreglo X4-04 (Historial/Detalle)
/// no cerró.
///
/// Lo que se fija (a diferencia del historial, que
/// ENMASCARA): para el no-dueño el protegido se EXCLUYE del
/// ranking entero — ni fila, ni posición, ni monto, ni
/// conteos que lo delaten — porque en un ranking un nombre
/// enmascarado con monto y posición identificaría igual.
/// El dueño sigue viendo todo, como hoy. La verificación
/// es por agregados (patrón ADJ-04): con una protegida con
/// ventas, el ranking del entrenador no la contiene y los
/// totales no la suman.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/localdb.dart';
import 'package:ironbody_gym/permisos_entrenador.dart';
import 'package:ironbody_gym/servicios.dart';
import 'package:ironbody_gym/ui/ranking_servicios.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'jornada_ayudas.dart';

Map<String, dynamic> _venta({
  int? clienteId = 10,
  String nombre = 'Ana',
  String tipo = 'dosis_sin_agua',
  int cantidad = 1,
  double precio = 600,
  String fecha = '2026-11-20',
  int casa = 0,
}) =>
    {
      'cliente_id': clienteId,
      'cliente_nombre': nombre,
      'tipo': tipo,
      'cantidad': cantidad,
      'precio_unitario': precio,
      'fecha': fecha,
      'casa': casa,
    };

void main() {
  group('G-A-36 · rankingServicios con protegidos', () {
    // La protegida (50) es la que MÁS gasta: si entrara,
    // sería la nº 1 del podio con 3.000.
    final ventas = <Map<String, dynamic>>[
      _venta(clienteId: 50, nombre: 'Protegida Uno', cantidad: 5),
      _venta(clienteId: 60, nombre: 'Cliente Normal', cantidad: 2),
      _venta(clienteId: 61, nombre: 'Otro Normal', cantidad: 1),
    ];

    test('el no-dueño: la protegida no existe en el ranking '
        'y los totales no la suman', () {
      final r = rankingServicios(ventas, clientesProtegidosIds: {50});
      expect(r.map((e) => e['cliente_id']), [60, 61],
          reason: 'ni la fila ni su posición: el podio se '
              'recalcula sin ella');
      expect(r.any((e) => e['cliente_nombre'] == 'Protegida Uno'),
          isFalse);
      final montoTotal =
          r.fold<double>(0, (s, e) => s + (e['monto'] as double));
      final unidadesTotal =
          r.fold<int>(0, (s, e) => s + (e['unidades'] as int));
      expect(montoTotal, 1800,
          reason: 'los 3.000 de la protegida no se suman');
      expect(unidadesTotal, 3,
          reason: 'sus 5 dosis no cuentan en ningún total');
    });

    test('el dueño (sin conjunto): todo como hoy, la '
        'protegida lidera', () {
      final r = rankingServicios(ventas);
      expect(r.map((e) => e['cliente_id']), [50, 60, 61]);
      expect(r.first['monto'], 3000);
    });

    test('cliente_id en TEXTO también se excluye', () {
      final r = rankingServicios([
        {
          'cliente_id': '50',
          'cliente_nombre': 'Protegida Uno',
          'tipo': 'dosis_sin_agua',
          'cantidad': 5,
          'precio_unitario': 600,
          'fecha': '2026-11-20',
          'casa': 0,
        },
        _venta(clienteId: 60, nombre: 'Cliente Normal', cantidad: 1),
      ], clientesProtegidosIds: {50});
      expect(r.map((e) => e['cliente_id']), [60]);
    });

    test('con `desde` (este mes) la exclusión también manda',
        () {
      final r = rankingServicios(ventas,
          desde: '2026-11-01', clientesProtegidosIds: {50});
      expect(r.map((e) => e['cliente_id']), [60, 61]);
    });
  });

  group('G-A-36 · motivoRankingVacio con protegidos', () {
    test('solo compraron protegidos → «sin_ventas» para el '
        'no-dueño (no se afirma «solo Casa» ni se delata '
        'actividad oculta)', () {
      expect(
          motivoRankingVacio(
              [_venta(clienteId: 50, nombre: 'Protegida Uno')],
              const [],
              clientesProtegidosIds: {50}),
          'sin_ventas');
    });

    test('protegidos + Casa visible → «solo_casa_o_sin_monto»',
        () {
      expect(
          motivoRankingVacio([
            _venta(clienteId: 50, nombre: 'Protegida Uno'),
            _venta(clienteId: 60, nombre: 'Casa', casa: 1),
          ], const [], clientesProtegidosIds: {50}),
          'solo_casa_o_sin_monto');
    });

    test('sin conjunto (dueño), solo protegidos sigue '
        'diciendo «solo_casa_o_sin_monto» como hoy', () {
      expect(
          motivoRankingVacio(
              [_venta(clienteId: 50, nombre: 'Protegida Uno')],
              const []),
          'solo_casa_o_sin_monto');
    });
  });

  group('G-A-36 · la pantalla del Ranking', () {
    setUpAll(() async {
      await jornadaSetUpAll();
      await jornadaCargarRoboto();
    });

    Future<void> sembrarEscenario(WidgetTester tester) async {
      await tester.runAsync(() async {
        await LocalDb.instance.upsertMirror('clientes', 50, {
          'id': 50,
          'nombre': 'Protegida Uno',
          'estado': 'activo',
          'protegido': 1,
        }, 1);
        await LocalDb.instance.upsertMirror('clientes', 60, {
          'id': 60,
          'nombre': 'Cliente Normal',
          'estado': 'activo',
          'protegido': 0,
        }, 1);
        // La protegida compra 5 dosis (3.000): sería la nº 1.
        await LocalDb.instance.upsertMirror('servicio_ventas', 77, {
          'id': 77,
          'fecha': '2026-11-20 10:30:00',
          'hora': '10:30',
          'tipo': 'dosis_sin_agua',
          'cantidad': 5,
          'precio_unitario': 600,
          'cliente_id': 50,
          'cliente_nombre': 'Protegida Uno',
          'vendedor_id': 735772141,
          'registrado_por': 735772141,
          'registrado_por_nombre': 'Jc',
          'metodo': 'efectivo',
          'pomo_id': 7,
          'casa': 0,
        }, 1);
        await LocalDb.instance.upsertMirror('servicio_ventas', 78, {
          'id': 78,
          'fecha': '2026-11-20 11:00:00',
          'hora': '11:00',
          'tipo': 'dosis_sin_agua',
          'cantidad': 1,
          'precio_unitario': 600,
          'cliente_id': 60,
          'cliente_nombre': 'Cliente Normal',
          'vendedor_id': 1403501391,
          'registrado_por': 1403501391,
          'registrado_por_nombre': 'Gabriel',
          'metodo': 'efectivo',
          'pomo_id': 7,
          'casa': 0,
        }, 1);
      });
    }

    /// El arnés siembra los permisos del entrenador SIN el
    /// de ranking; aquí se re-siembre la foto de Gabriel con
    /// `can_ver_ranking_servicios` concedido por el dueño
    /// (el escenario del hallazgo).
    Future<void> concederRankingGabriel(WidgetTester tester) async {
      await tester.runAsync(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
            'cache_permisos_entrenador_json@gabriel',
            jsonEncode({
              'can_cobrar_pagos': true,
              'can_inscribir_clientes': true,
              'can_editar_fichas': true,
              'can_gestionar_turnos': true,
              'can_registrar_gastos': true,
              'can_vender_suplementos': true,
              'can_view_payroll': true,
              'can_ver_ranking_servicios': true,
            }));
        await prefs.setBool('cache_entrenador_activo@gabriel', true);
        await prefs.setBool(
            'cache_entrenador_habilitado@gabriel', true);
        PermisosEntrenador().limpiar();
        await PermisosEntrenador().cargar();
      });
    }

    testWidgets(
        'ENTRENADOR con permiso de ranking: la protegida no '
        'aparece ni suma; el normal lidera', (tester) async {
      jornadaViewport(tester);
      await jornadaPreparar(tester);
      await jornadaSesionEntrenador(tester);
      await concederRankingGabriel(tester);
      await sembrarEscenario(tester);
      await tester.pumpWidget(
          const MaterialApp(home: RankingServiciosScreen()));
      await jornadaDrenar(tester);
      expect(find.textContaining('Cliente Normal'), findsOneWidget,
          reason: 'el cliente normal sí está en el ranking');
      expect(find.textContaining('Protegida Uno'), findsNothing,
          reason: 'G-A-36: el nombre de la protegida no se ve');
      expect(find.textContaining('3000'), findsNothing,
          reason: 'G-A-36: su gasto (3.000) no se ve ni suma');
      expect(find.textContaining('600 CUP'), findsOneWidget,
          reason: 'el único monto visible es el del normal');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'DUEÑO: el ranking sigue completo, la protegida '
        'lidera con su gasto', (tester) async {
      jornadaViewport(tester);
      await jornadaPreparar(tester);
      await jornadaSesionDueno(tester);
      await sembrarEscenario(tester);
      await tester.pumpWidget(
          const MaterialApp(home: RankingServiciosScreen()));
      await jornadaDrenar(tester);
      expect(find.textContaining('Protegida Uno'), findsOneWidget);
      expect(find.textContaining('Cliente Normal'), findsOneWidget);
      expect(find.textContaining('3.000 CUP'), findsOneWidget,
          reason: 'el dueño ve el gasto de la protegida');
      // Orden del podio: la protegida (3.000) va por encima
      // del normal (600).
      final yProtegida =
          tester.getTopLeft(find.textContaining('Protegida Uno')).dy;
      final yNormal =
          tester.getTopLeft(find.textContaining('Cliente Normal')).dy;
      expect(yProtegida, lessThan(yNormal),
          reason: 'la protegida lidera el podio del dueño');
      expect(tester.takeException(), isNull);
    });
  });
}
