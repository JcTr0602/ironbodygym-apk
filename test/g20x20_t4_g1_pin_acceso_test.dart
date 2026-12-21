// 20×20 T4 · Grupo 1 (pin-y-acceso-cliente) — S13-32/S13-33
// se prueban sobre la función pura del selector del candado;
// S03-140/141/142/146/147/149/150/151 y S19 D-03/D-04 se
// fijan con pines de fuente, el estilo de la casa para las
// invariantes de estado de estas pantallas (ver
// g150_o4a_a6b20_acceso_reset_test).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbody_gym/invitados.dart';
import 'package:ironbody_gym/ui/panel_candado.dart';

InvitadoResumen _inv(String id, String nombre, String estado,
        {String telefono = ''}) =>
    InvitadoResumen(
        id: id, nombre: nombre, telefono: telefono, estado: estado);

void main() {
  final clientes = <Map<String, dynamic>>[
    {'id': 205, 'nombre': 'Jctr0602', 'telefono': '58191577'},
    {'id': 2050, 'nombre': 'Otro Cliente', 'telefono': '51112233'},
    {'id': 77, 'nombre': 'María Pérez', 'telefono': '53220011'},
    {'id': 78, 'nombre': 'Sin Telefono', 'telefono': ''},
  ];
  final invitados = <InvitadoResumen>[
    _inv('uuid-1', 'Mario Invitado', 'activo', telefono: '51001122'),
    _inv('uuid-2', 'Invitado Seco', 'activo'),
  ];

  group('S13-32 · el id se encuentra parcial y con ceros', () {
    test('un id parcial encuentra por el principio', () {
      final r = personasCandadoFiltradas(
          clientes: clientes, invitados: invitados, consulta: '205');
      // 205 exacto y 2050 por principio: candidatas a elegir.
      expect(r.map((p) => p.id), containsAll(['205', '2050']));
    });

    test('un id con ceros a la izquierda encuentra', () {
      final r = personasCandadoFiltradas(
          clientes: clientes, invitados: invitados, consulta: '0077');
      expect(r.single.id, '77');
    });

    test('el id exacto sigue encontrando solo el suyo si no '
        'hay otro que empiece igual', () {
      final r = personasCandadoFiltradas(
          clientes: clientes, invitados: invitados, consulta: '78');
      // 78 tiene menos de 3 dígitos de consulta: no entra la
      // vía de dígitos (como el teléfono) — se busca por nombre.
      expect(r.any((p) => p.id == '78'), isFalse);
    });
  });

  group('S13-33 · el detalle enseña el teléfono', () {
    test('cliente con teléfono: «Cliente #id · teléfono»', () {
      final r = personasCandadoFiltradas(
          clientes: clientes, invitados: invitados, consulta: 'Jctr');
      expect(r.single.detalle, 'Cliente #205 · 58191577');
    });

    test('cliente sin teléfono: el detalle queda pelado', () {
      final r = personasCandadoFiltradas(
          clientes: clientes, invitados: invitados, consulta: 'Sin Telefono');
      expect(r.single.detalle, 'Cliente #78');
    });

    test('invitado con y sin teléfono', () {
      final con = personasCandadoFiltradas(
          clientes: clientes, invitados: invitados, consulta: 'Mario');
      expect(con.single.detalle, 'Invitado · 51001122');
      final sin = personasCandadoFiltradas(
          clientes: clientes, invitados: invitados, consulta: 'Seco');
      expect(sin.single.detalle, 'Invitado');
    });
  });

  group('pines de fuente · ficha de acceso y PIN de la app', () {
    final ficha =
        File('lib/ui/ficha_acceso_app.dart').readAsStringSync();
    final pin = File('lib/ui/pin_lock.dart').readAsStringSync();

    test('S03-141 · el reset de didUpdateWidget incluye '
        '_sinConfirmar', () {
      final i = ficha.indexOf(
          'void didUpdateWidget(SeccionAccesoAppFicha oldWidget)');
      final j = ficha.indexOf('_alMontar();', i);
      expect(i, greaterThanOrEqualTo(0));
      expect(ficha.substring(i, j), contains('_sinConfirmar = false;'));
    });

    test('S03-140 · la conversión nace «en verificación» y '
        'la rama se pinta antes que «sin acceso»', () {
      expect(ficha, contains('bool _conversionEnVerificacion = true;'));
      expect(ficha, contains("acceso == null && _conversionEnVerificacion"));
      expect(ficha, contains("'conversion-verificando'"));
      // La vía directa exige verificación de esta sesión.
      expect(ficha, contains('verificado && !cache.esPersistido'));
    });

    test('S03-142 · la clave conversion-no-verificada existe '
        'en CruceEstados', () {
      expect(ficha, contains("'conversion-no-verificada'"));
    });

    test('S03-146 · el aviso sin-confirmar va como AvisoEstado '
        'antes del contenido', () {
      final aviso = ficha.indexOf("if (_sinConfirmar) ...[");
      final cruce = ficha.indexOf('CruceEstados(');
      expect(aviso, greaterThanOrEqualTo(0));
      expect(aviso, lessThan(cruce));
      expect(ficha.substring(aviso, cruce),
          contains('TipoAviso.aviso'));
    });

    test('S03-149 · la recarga tras generar va capturada y el '
        'modal no depende de ella', () {
      expect(ficha, contains("'pin_recarga_fallo'"));
    });

    test('S03-150 · la revocación con timeout lee la foto '
        'recargada', () {
      expect(ficha, contains('final okRecarga ='));
      expect(ficha, contains("tras.estado == 'revocado'"));
    });

    test('S03-151 · generar mira también _revocando', () {
      expect(ficha, contains('if (_generandoPin || _revocando) return;'));
    });

    test('S19 D-03 · el teclado es inerte con el guardado '
        'dañado', () {
      final i = pin.indexOf('final tecladoInerte');
      expect(pin.substring(i, i + 220), contains('_pinDanado'));
    });

    test('S19 D-04 · _verificando se libera DESPUÉS de '
        'comprobar el bloqueo', () {
      final i = pin.indexOf('if (!await _avisarSiBloqueado() && mounted)');
      final j = pin.indexOf(
          'if (mounted) setState(() => _verificando = false);', i);
      expect(i, greaterThanOrEqualTo(0));
      expect(j, greaterThan(i));
      // Y el PIN tecleado se limpia sin liberar la bandera.
      expect(pin, contains("setState(() => _pin = '');"));
    });
  });
}
