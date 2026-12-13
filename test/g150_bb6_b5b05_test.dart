/// 1.50 (B5b-05) — los restos en naranja crudo que F2S-02
/// dejó fuera pasan al rol textoNaranja(context): el
/// rayo de la cabecera de Acciones, el icono por defecto
/// de FilaLibro, el icono/check por defecto de
/// TarjetaDecision, los radios de los selectores y la
/// cifra de hoy del gráfico. El spinner de
/// EstadoCargando también (la nota lo cuenta como resto
/// tipográfico, no error de contraste). Los degradados y
/// fondos gráficos conservan el naranja gráfico.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';

void main() {
  test('los sitios citados ya no usan el naranja crudo', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    // FilaLibro: el icono por defecto ya no es naranja crudo.
    final i = s.indexOf('class FilaLibro');
    final fila = s.substring(i, i + 3600);
    expect(fila.contains('color: colorIcono ?? AppColores.naranja'),
        isFalse);
    expect(fila.contains('AppColores.textoNaranja(context)'), isTrue);
    // TarjetaDecision: check de selección en el rol (el
    // borde de selección es gráfico y conserva la marca).
    final j = s.indexOf('class TarjetaDecision');
    final td = s.substring(j, j + 9000);
    expect(td.contains('size: 18, color: AppColores.naranja'),
        isFalse);
    expect(td.contains('AppColores.textoNaranja(context)'), isTrue);
    // Selectores: radios en el rol.
    final k = s.indexOf('_elegirOpcionSelector');
    final sel = s.substring(k, k + 2200);
    expect(sel.contains('? AppColores.naranja'), isFalse);
    expect(sel.contains('AppColores.textoNaranja'), isTrue);
    // Gráfico: la cifra de hoy (texto) en el rol.
    final g = s.indexOf('class GraficoBarrasDiarias');
    final gr = s.substring(g, g + 9000);
    expect(gr.contains('color: AppColores.naranja,'), isFalse);
    expect(gr.contains('AppColores.textoNaranja(context)'), isTrue);
    // EstadoCargando: spinner en el rol por brillo.
    final e = s.indexOf('class EstadoCargando');
    final ec = s.substring(e, e + 900);
    expect(ec.contains('const CircularProgressIndicator(color: '
        'AppColores.naranja)'), isFalse);
    expect(ec.contains('AppColores.textoNaranja(context)'), isTrue);
  });

  testWidgets('FilaLibro: icono por defecto en textoNaranja',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(
        body: FilaLibro(
          icono: Icons.payments_rounded,
          concepto: 'Cobro',
          monto: '100',
        ),
      ),
    ));
    final icono = tester.widget<Icon>(find.byIcon(Icons.payments_rounded));
    expect(icono.color, AppColores.naranjaTextoOscuro);
  });
}
