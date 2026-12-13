/// 1.50 (B5b-08, MATIZADA) — la unificación de avatares
/// que F3B-49 dejó prevista como «la pieza siguiente»:
/// UNA receta de avatar — aro con el borde del tema y
/// respaldo de iniciales en el rol naranja sobre su
/// tinte — para AvatarPersona y AvatarCliente (las
/// escalas de tamaño de cada uno se conservan: son de
/// rol, lista/ficha frente a s/m/l/xl/perfil). Y
/// AvatarClienteConFoto por fin PROPAGA estadoFoto y
/// borde a AvatarCliente (antes los tragaba).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/ui/componentes.dart';
import 'package:ironbody_gym/ui/diseno.dart';
import 'package:ironbody_gym/ui/transversales.dart';

void main() {
  testWidgets('AvatarPersona: aro y respaldo como AvatarCliente',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTema.tacticoOscuro(),
      home: const Scaffold(body: AvatarPersona(nombre: 'Ana Pérez')),
    ));
    final circulo =
        tester.widget<CircleAvatar>(find.byType(CircleAvatar));
    expect(circulo.backgroundColor,
        AppColores.naranja.withValues(alpha: 0.15));
    final iniciales = tester.widget<Text>(find.text('AP'));
    expect(iniciales.style!.color, AppColores.naranjaTextoOscuro);
    // El aro: un contenedor circular con el borde del tema.
    final aro = tester
        .widgetList<Container>(find.ancestor(
            of: find.byType(CircleAvatar),
            matching: find.byType(Container)))
        .where((c) {
      final d = c.decoration;
      return d is BoxDecoration && d.border != null;
    });
    expect(aro, isNotEmpty);
  });

  test('AvatarClienteConFoto declara y propaga estado y borde', () {
    final s = File('lib/ui/componentes.dart').readAsStringSync();
    final i = s.indexOf('class AvatarClienteConFoto');
    final tramo = s.substring(i, i + 5200);
    expect(tramo.contains('final String? estadoFoto;'), isTrue);
    expect(tramo.contains('final Color? colorBorde;'), isTrue);
    expect(tramo.contains('estadoFoto: widget.estadoFoto'), isTrue);
    expect(tramo.contains('colorBorde: widget.colorBorde'), isTrue);
    expect(tramo.contains('grosorBorde: widget.grosorBorde'), isTrue);
  });
}
